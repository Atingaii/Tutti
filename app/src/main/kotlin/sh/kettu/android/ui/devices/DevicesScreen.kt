package cn.sparkon.tutti.ui.devices

import android.content.ContentValues
import android.content.Context
import android.graphics.BitmapFactory
import android.graphics.SurfaceTexture
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.view.Surface
import android.view.TextureView
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AllowLandscapeEffect
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.collectSliceAsState
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import sh.kettu.kit.core.str
import sh.kettu.kit.model.MobileDevice
import sh.kettu.kit.model.MobileDeviceAcks
import sh.kettu.kit.model.MobileDeviceButton
import sh.kettu.kit.model.MobileDeviceCodec
import sh.kettu.kit.model.MobileDeviceEnvironment
import sh.kettu.kit.model.MobileDeviceEvent
import sh.kettu.kit.model.MobileDeviceFlow
import sh.kettu.kit.model.MobileDeviceFrame
import sh.kettu.kit.model.MobileDeviceFrameGate
import sh.kettu.kit.model.MobileDeviceInput
import sh.kettu.kit.model.MobileDeviceInputQueue
import sh.kettu.kit.model.MobileDeviceProblem
import sh.kettu.kit.model.MobileDeviceScreen
import sh.kettu.kit.model.MobileDeviceStreamState
import sh.kettu.kit.model.MobileDeviceVideoFormat
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

// ============================================================================
// 远程移动设备投屏与交互控制面板（1:1 复刻 iOS DeviceScreenView / MobileDevicesModel）
// ============================================================================

/**
 * 远程移动设备控制面板。
 *
 * 列出主机上连接的 iOS 模拟器、Android 仿真器与真机，支持启动与订阅实时投屏帧，
 * 支持手指点击与拖拽换算设备坐标下发远程触控，以及底部硬件键栏（Home / Back / Lock / Rotate / Screenshot）与远程文本输入。
 */
@Composable
fun DevicesPanelScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    onBack: () -> Unit,
) {
    // 远程设备投屏页面允许手机端横屏查看，退出自动恢复竖屏锁定
    AllowLandscapeEffect()
    val colors = Palette.colors
    val context = LocalContext.current
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()

    var environment by remember(host.id) { mutableStateOf<MobileDeviceEnvironment?>(null) }
    var devices by remember(host.id) { mutableStateOf<List<MobileDevice>>(emptyList()) }
    var selectedId by remember(host.id, sessionRef.sessionId) { mutableStateOf<String?>(null) }
    var activeDeviceId by remember(host.id, sessionRef.sessionId) { mutableStateOf<String?>(null) }

    var screenSpec by remember { mutableStateOf<MobileDeviceScreen?>(null) }
    var streamState by remember { mutableStateOf(MobileDeviceStreamState.STARTING) }
    var streamError by remember { mutableStateOf<String?>(null) }
    var frameBitmap by remember { mutableStateOf<ImageBitmap?>(null) }
    var hardwareFrameReady by remember { mutableStateOf(false) }
    var hardwareFrameSize by remember { mutableStateOf(IntSize.Zero) }
    var lastFrameAtMs by remember { mutableStateOf(0L) }

    // 独立线程 MediaCodec 硬件视频解码器（H.264 / HEVC 直出 TextureView Surface，静图或异常时自动平滑降级）
    val videoDecoder = remember(host.id, sessionRef.sessionId) {
        DeviceVideoDecoder(
            onHardwareFrameRendered = { w, h ->
                scope.launch(Dispatchers.Main.immediate) {
                    hardwareFrameReady = true
                    if (w > 0 && h > 0) hardwareFrameSize = IntSize(w, h)
                    lastFrameAtMs = System.currentTimeMillis()
                    streamState = MobileDeviceStreamState.LIVE
                }
            },
            onDecoderUnavailable = {
                scope.launch(Dispatchers.Main.immediate) {
                    hardwareFrameReady = false
                }
            },
        )
    }
    var attachedSurface by remember { mutableStateOf<Surface?>(null) }

    var loading by remember(host.id) { mutableStateOf(true) }
    var loadError by remember(host.id) { mutableStateOf<String?>(null) }
    var openingDevice by remember { mutableStateOf(false) }
    var takingScreenshot by remember { mutableStateOf(false) }

    var textInput by remember { mutableStateOf("") }
    var lastTouchNorm by remember { mutableStateOf<Offset?>(null) }
    var canvasPxSize by remember { mutableStateOf(IntSize.Zero) }

    // 流控状态机：门控、帧确认合并与输入有序队列
    val frameGate = remember { MobileDeviceFrameGate() }
    val frameAcks = remember { MobileDeviceAcks() }
    val inputQueue = remember { MobileDeviceInputQueue() }
    var sendingInput by remember { mutableStateOf(false) }

    fun enqueueInput(input: MobileDeviceInput) {
        val devId = activeDeviceId ?: return
        inputQueue.add(input)
        if (sendingInput) return
        sendingInput = true
        scope.launch {
            while (true) {
                val next = inputQueue.next() ?: break
                runCatching { host.devices.input(devId, sessionRef.sessionId, next) }
            }
            sendingInput = false
        }
    }

    fun acknowledgeFrame(devId: String, seq: Int) {
        if (!frameAcks.done(seq)) return
        scope.launch {
            delay(5)
            val latest = frameAcks.take() ?: return@launch
            runCatching { host.devices.ack(devId, sessionRef.sessionId, latest) }
        }
    }

    suspend fun refreshScreenshotFrame(devId: String) {
        runCatching {
            val png = host.devices.screenshot(devId, sessionRef.sessionId)
            val bmp = withContext(Dispatchers.Default) {
                BitmapFactory.decodeByteArray(png, 0, png.size)?.asImageBitmap()
            }
            if (bmp != null) {
                frameBitmap = bmp
                lastFrameAtMs = System.currentTimeMillis()
                if (streamState == MobileDeviceStreamState.STARTING) {
                    streamState = MobileDeviceStreamState.LIVE
                }
            }
        }
    }

    suspend fun startWatchingDevice(device: MobileDevice) {
        // 先取消先前设备的订阅
        activeDeviceId?.takeIf { it != device.id }?.let { prev ->
            runCatching { host.devices.unwatch(prev, sessionRef.sessionId) }
        }
        openingDevice = true
        streamError = null
        frameBitmap = null
        hardwareFrameReady = false
        hardwareFrameSize = IntSize.Zero
        videoDecoder.reset()
        frameGate.lost()
        frameAcks.reset()
        streamState = MobileDeviceStreamState.STARTING

        runCatching {
            val opened = host.devices.open(device.id, sessionRef.sessionId)
            activeDeviceId = opened.id
            selectedId = opened.id
            val spec = host.devices.watch(opened.id, sessionRef.sessionId)
            if (spec != null) {
                screenSpec = spec
                videoDecoder.updateScreenHint(spec.width, spec.height)
            }
            // 先主动抓一帧首图，确保在首个关键帧到达前也能毫秒级展示画面
            refreshScreenshotFrame(opened.id)
        }.onFailure { err ->
            streamState = MobileDeviceStreamState.ERROR
            streamError = err.message ?: KettuStrings.t("Could not open device")
        }
        openingDevice = false
    }

    suspend fun loadDevices() {
        loading = devices.isEmpty()
        loadError = null
        runCatching {
            environment = runCatching { host.devices.environment() }.getOrNull()
            val list = host.devices.list()
            devices = list
            if (selectedId == null) {
                val preferred = list.firstOrNull { it.sessionId == sessionRef.sessionId }
                    ?: list.firstOrNull { it.state == MobileDevice.State.BOOTED || it.state == MobileDevice.State.CONNECTED }
                    ?: list.firstOrNull()
                if (preferred != null) {
                    selectedId = preferred.id
                    if (preferred.state == MobileDevice.State.BOOTED || preferred.state == MobileDevice.State.CONNECTED) {
                        startWatchingDevice(preferred)
                    }
                }
            }
        }.onFailure { err ->
            loadError = err.message ?: KettuStrings.t("Could not list devices")
        }
        loading = false
    }

    LaunchedEffect(host.id, sessionRef.sessionId) {
        loadDevices()
    }

    // 离开页面时释放视频流观察与硬件 MediaCodec 资源，防止解码器实例泄漏
    DisposableEffect(host.id, sessionRef.sessionId) {
        onDispose {
            videoDecoder.release()
            attachedSurface?.release()
            attachedSurface = null
            val current = activeDeviceId
            if (current != null) {
                scope.launch { runCatching { host.devices.unwatch(current, sessionRef.sessionId) } }
            }
        }
    }

    // 监听主机推送的设备列表变更、屏幕规格、流状态与投屏帧事件
    LaunchedEffect(host.id) {
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            val type = obj.str("type") ?: raw.name
            if (!MobileDeviceEvent.isDeviceEvent(type)) return@collect
            val event = runCatching { MobileDeviceEvent.fromJson(obj) }.getOrNull() ?: return@collect
            when (event) {
                is MobileDeviceEvent.Changed -> {
                    devices = event.devices
                }
                is MobileDeviceEvent.Screen -> {
                    if (event.deviceId == activeDeviceId) {
                        screenSpec = event.screen
                        videoDecoder.updateScreenHint(event.screen.width, event.screen.height)
                    }
                }
                is MobileDeviceEvent.Stream -> {
                    if (event.deviceId == activeDeviceId) {
                        streamState = event.state
                        streamError = event.error
                        if (event.state == MobileDeviceStreamState.STOPPED || event.state == MobileDeviceStreamState.ERROR) {
                            videoDecoder.reset()
                            hardwareFrameReady = false
                        }
                    }
                }
                is MobileDeviceEvent.Frame -> {
                    val f = event.frame
                    if (f.deviceId != activeDeviceId) return@collect
                    when (frameGate.admit(f.kind)) {
                        MobileDeviceFrameGate.Step.CONFIGURE -> {
                            videoDecoder.configure(f.data, MobileDeviceCodec.fromWebCodecs(screenSpec?.codec))
                            acknowledgeFrame(f.deviceId, f.seq)
                        }
                        MobileDeviceFrameGate.Step.SEED -> {
                            val bmp = withContext(Dispatchers.Default) {
                                BitmapFactory.decodeByteArray(f.data, 0, f.data.size)?.asImageBitmap()
                            }
                            if (bmp != null) {
                                frameBitmap = bmp
                                lastFrameAtMs = System.currentTimeMillis()
                                streamState = MobileDeviceStreamState.LIVE
                            }
                            acknowledgeFrame(f.deviceId, f.seq)
                        }
                        MobileDeviceFrameGate.Step.DECODE -> {
                            // 静图帧（JPEG/PNG）直接位图渲染；视频压缩单元（H.264/HEVC）走 MediaCodec 硬件解码
                            if (MobileDeviceVideoFormat.isStillImageFrame(f.data)) {
                                val bmp = withContext(Dispatchers.Default) {
                                    BitmapFactory.decodeByteArray(f.data, 0, f.data.size)?.asImageBitmap()
                                }
                                if (bmp != null) {
                                    hardwareFrameReady = false
                                    frameBitmap = bmp
                                    lastFrameAtMs = System.currentTimeMillis()
                                    streamState = MobileDeviceStreamState.LIVE
                                }
                                acknowledgeFrame(f.deviceId, f.seq)
                            } else {
                                videoDecoder.decodeFrame(
                                    accessUnit = f.data,
                                    isKeyFrame = f.kind == MobileDeviceFrame.Kind.KEY,
                                ) { rendered ->
                                    if (!rendered && f.kind == MobileDeviceFrame.Kind.KEY) {
                                        frameGate.lost()
                                    }
                                    acknowledgeFrame(f.deviceId, f.seq)
                                }
                            }
                        }
                        MobileDeviceFrameGate.Step.SKIP -> acknowledgeFrame(f.deviceId, f.seq)
                    }
                }
                is MobileDeviceEvent.Opened -> {
                    if (event.sessionId == sessionRef.sessionId && selectedId == null) {
                        selectedId = event.deviceId
                    }
                }
                MobileDeviceEvent.Restarted -> {
                    loadDevices()
                }
                is MobileDeviceEvent.Other -> Unit
            }
        }
    }

    // 兜底刷新：仅当硬件解码未持续出帧且超过 900ms 无新位图帧时才拉取快照，硬件流正常时零轮询
    LaunchedEffect(activeDeviceId, streamState) {
        val devId = activeDeviceId ?: return@LaunchedEffect
        while (isActive && streamState != MobileDeviceStreamState.STOPPED && streamState != MobileDeviceStreamState.ERROR) {
            delay(900)
            val now = System.currentTimeMillis()
            val latestRender = maxOf(lastFrameAtMs, videoDecoder.lastRenderedTimestampMs())
            if (now - latestRender >= 850L) {
                refreshScreenshotFrame(devId)
            }
        }
    }

    val selectedDevice = remember(devices, selectedId) {
        devices.firstOrNull { it.id == selectedId }
    }
    val operator = selectedDevice?.operatedBy
    val agentOperating = operator != null && !operator.user
    val userTookOver = operator?.user == true

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding()
            .imePadding(),
    ) {
        SecondaryTopBar(
            title = KettuStrings.t("Devices"),
            subtitle = selectedDevice?.name ?: host.state.collectSliceAsState { it.name }.value,
            onBack = onBack,
            trailing = {
                val refreshLabel = KettuStrings.t("Refresh")
                Box(
                    modifier = Modifier
                        .size(48.dp)
                        .semantics {
                            contentDescription = refreshLabel
                            role = Role.Button
                        }
                        .clip(CircleShape)
                        .clickable {
                            scope.launch {
                                loadDevices()
                                activeDeviceId?.let { refreshScreenshotFrame(it) }
                            }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Box(
                        modifier = Modifier
                            .size(36.dp)
                            .clip(CircleShape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, CircleShape),
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Refresh, size = 16.dp, tint = colors.ink)
                    }
                }
            },
        )

        // 顶部设备横向切换胶囊条
        if (devices.isNotEmpty()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.app)
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 12.dp, vertical = 7.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                devices.forEach { dev ->
                    val isSelected = dev.id == selectedId
                    val isLive = dev.state == MobileDevice.State.BOOTED || dev.state == MobileDevice.State.CONNECTED
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(10.dp))
                            .background(if (isSelected) colors.controlTint else colors.subtle)
                            .border(
                                0.5.dp,
                                if (isSelected) colors.control else colors.line,
                                RoundedCornerShape(10.dp),
                            )
                            .clickable {
                                selectedId = dev.id
                                scope.launch { startWatchingDevice(dev) }
                            }
                            .padding(horizontal = 10.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(if (isLive) colors.online else colors.faint),
                        )
                        KettuIconView(
                            icon = if (dev.kind == MobileDevice.Kind.PHYSICAL) KettuIcon.Phone else KettuIcon.Devices,
                            size = 14.dp,
                            tint = if (isSelected) colors.control else colors.ink2,
                        )
                        Text(
                            text = dev.name,
                            style = KettuType.tag.copy(fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium),
                            color = if (isSelected) colors.control else colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = if (dev.platform == MobileDevice.Platform.IOS) "iOS" else "Android",
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        // Agent 操作中 / 接管控制条
        if (selectedDevice != null && (agentOperating || userTookOver)) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(if (agentOperating) colors.attTint else colors.controlTint)
                    .padding(horizontal = 14.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = if (agentOperating) {
                        KettuStrings.tf("%@ is using this device", operator?.agentName ?: "Agent")
                    } else {
                        KettuStrings.t("You are controlling this device")
                    },
                    style = KettuType.facts,
                    color = if (agentOperating) colors.att else colors.primaryInk,
                    modifier = Modifier.weight(1f),
                )
                if (agentOperating) {
                    KettuButton(
                        text = KettuStrings.t("Take over"),
                        compact = true,
                        onClick = {
                            scope.launch {
                                runCatching { host.devices.stopAgent(selectedDevice.id, sessionRef.sessionId) }
                            }
                        },
                    )
                } else {
                    KettuButton(
                        text = KettuStrings.t("Hand back"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        onClick = {
                            scope.launch {
                                runCatching { host.devices.handBack(selectedDevice.id, sessionRef.sessionId) }
                            }
                        },
                    )
                }
            }
        }

        // 主体投屏画布区域
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .background(colors.desk)
                .padding(12.dp),
            contentAlignment = Alignment.Center,
        ) {
            when {
                loading && devices.isEmpty() -> {
                    CircularProgressIndicator(color = colors.control)
                }
                loadError != null && devices.isEmpty() -> {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            KettuIconView(icon = KettuIcon.Alert, size = 30.dp, tint = colors.faint)
                            SelectionContainer {
                                Text(text = loadError.orEmpty(), style = KettuType.body, color = colors.ink2)
                            }
                            KettuButton(text = KettuStrings.t("Try again"), compact = true, onClick = { scope.launch { loadDevices() } })
                        }
                    }
                }
                devices.isEmpty() -> {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            KettuIconView(icon = KettuIcon.Devices, size = 34.dp, tint = colors.faint)
                            Text(text = KettuStrings.t("No devices found"), style = KettuType.navTitle, color = colors.ink)
                            val envHint = environment?.problems?.firstOrNull()?.let { problemLabel(it) }
                                ?: KettuStrings.t("Connect a phone or boot an iOS simulator / Android emulator on your computer.")
                            Text(text = envHint, style = KettuType.facts, color = colors.ink3)
                            KettuButton(text = KettuStrings.t("Refresh"), icon = KettuIcon.Refresh, compact = true, onClick = {
                                scope.launch { loadDevices() }
                            })
                        }
                    }
                }
                selectedDevice != null && selectedDevice.problems.isNotEmpty() && frameBitmap == null -> {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            SelectionContainer {
                                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Text(text = selectedDevice.name, style = KettuType.navTitle, color = colors.ink)
                                    selectedDevice.problems.forEach { p ->
                                        Text(text = "• ${problemLabel(p)}", style = KettuType.facts, color = colors.warning)
                                    }
                                }
                            }
                            Spacer(Modifier.height(4.dp))
                            KettuButton(
                                text = KettuStrings.t("Connect anyway"),
                                compact = true,
                                onClick = { scope.launch { startWatchingDevice(selectedDevice) } },
                            )
                        }
                    }
                }
                openingDevice && frameBitmap == null -> {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        CircularProgressIndicator(color = colors.control)
                        Text(text = KettuStrings.t("Starting device screen…"), style = KettuType.facts, color = colors.ink3)
                    }
                }
                streamState == MobileDeviceStreamState.ERROR && frameBitmap == null -> {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            SelectionContainer {
                                Column(
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Text(text = KettuStrings.t("Stream interrupted"), style = KettuType.navTitle, color = colors.ink)
                                    if (!streamError.isNullOrBlank()) {
                                        Text(text = streamError!!, style = KettuType.facts, color = colors.dangerStrong)
                                    }
                                }
                            }
                            selectedDevice?.let { dev ->
                                KettuButton(text = KettuStrings.t("Reconnect"), compact = true, onClick = {
                                    scope.launch { startWatchingDevice(dev) }
                                })
                            }
                        }
                    }
                }
                hardwareFrameReady || frameBitmap != null -> {
                    val bmp = frameBitmap
                    val aspect = remember(screenSpec, hardwareFrameSize, bmp?.width, bmp?.height) {
                        val w = (screenSpec?.width?.takeIf { it > 0 }
                            ?: hardwareFrameSize.width.takeIf { it > 0 }
                            ?: bmp?.width
                            ?: 9).toFloat()
                        val h = (screenSpec?.height?.takeIf { it > 0 }
                            ?: hardwareFrameSize.height.takeIf { it > 0 }
                            ?: bmp?.height
                            ?: 16).toFloat()
                        (w / h).coerceIn(0.35f, 2.5f)
                    }
                    // 等比居中手机投屏框（优先 MediaCodec 硬件直出 TextureView + 静图平滑兜底）+ 完整指针触控映射
                    Box(
                        modifier = Modifier
                            .fillMaxHeight()
                            .aspectRatio(aspect, matchHeightConstraintsFirst = true)
                            .clip(RoundedCornerShape(18.dp))
                            .background(Color.Black)
                            .border(0.5.dp, colors.lineStrong, RoundedCornerShape(18.dp))
                            .onSizeChanged { canvasPxSize = it }
                            .pointerInput(activeDeviceId, agentOperating) {
                                if (activeDeviceId == null || agentOperating) return@pointerInput
                                awaitEachGesture {
                                    val down = awaitFirstDown(requireUnconsumed = false)
                                    val w = size.width.coerceAtLeast(1).toFloat()
                                    val h = size.height.coerceAtLeast(1).toFloat()
                                    val startNx = (down.position.x / w).coerceIn(0f, 1f)
                                    val startNy = (down.position.y / h).coerceIn(0f, 1f)
                                    lastTouchNorm = Offset(startNx, startNy)
                                    enqueueInput(
                                        MobileDeviceInput.Touch(
                                            phase = MobileDeviceInput.TouchPhase.BEGIN,
                                            x = startNx.toDouble(),
                                            y = startNy.toDouble(),
                                            finger = 0,
                                        ),
                                    )
                                    var curNx = startNx
                                    var curNy = startNy
                                    while (true) {
                                        val event = awaitPointerEvent()
                                        val change = event.changes.firstOrNull() ?: break
                                        curNx = (change.position.x / w).coerceIn(0f, 1f)
                                        curNy = (change.position.y / h).coerceIn(0f, 1f)
                                        if (change.pressed) {
                                            lastTouchNorm = Offset(curNx, curNy)
                                            enqueueInput(
                                                MobileDeviceInput.Touch(
                                                    phase = MobileDeviceInput.TouchPhase.MOVE,
                                                    x = curNx.toDouble(),
                                                    y = curNy.toDouble(),
                                                    finger = 0,
                                                ),
                                            )
                                        } else {
                                            enqueueInput(
                                                MobileDeviceInput.Touch(
                                                    phase = MobileDeviceInput.TouchPhase.END,
                                                    x = curNx.toDouble(),
                                                    y = curNy.toDouble(),
                                                    finger = 0,
                                                ),
                                            )
                                            lastTouchNorm = null
                                            // 仅在未走硬件实时流时补抓一帧截图反馈操作结果
                                            activeDeviceId?.let { devId ->
                                                scope.launch {
                                                    delay(220)
                                                    if (System.currentTimeMillis() - videoDecoder.lastRenderedTimestampMs() >= 500L) {
                                                        refreshScreenshotFrame(devId)
                                                    }
                                                }
                                            }
                                            break
                                        }
                                    }
                                }
                            },
                    ) {
                        // MediaCodec 硬件解码输出层（TextureView 原生支持圆角裁剪与叠加层合成）
                        AndroidView(
                            factory = { ctx ->
                                TextureView(ctx).apply {
                                    isOpaque = true
                                    surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                                        override fun onSurfaceTextureAvailable(st: SurfaceTexture, w: Int, h: Int) {
                                            val newSurface = Surface(st)
                                            attachedSurface?.release()
                                            attachedSurface = newSurface
                                            videoDecoder.attachSurface(newSurface, w, h)
                                        }

                                        override fun onSurfaceTextureSizeChanged(st: SurfaceTexture, w: Int, h: Int) {
                                            videoDecoder.updateScreenHint(w, h)
                                        }

                                        override fun onSurfaceTextureDestroyed(st: SurfaceTexture): Boolean {
                                            videoDecoder.attachSurface(null, 0, 0)
                                            attachedSurface?.release()
                                            attachedSurface = null
                                            return true
                                        }

                                        override fun onSurfaceTextureUpdated(st: SurfaceTexture) = Unit
                                    }
                                }
                            },
                            modifier = Modifier.fillMaxSize(),
                        )
                        // 首帧占位或静图降级显示：一旦硬件帧上屏即自动让位，零黑屏切换
                        if (!hardwareFrameReady && bmp != null) {
                            Image(
                                bitmap = bmp,
                                contentDescription = selectedDevice?.name,
                                contentScale = ContentScale.FillBounds,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                        // 实时触控点反馈光环
                        val touchPt = lastTouchNorm
                        if (touchPt != null && canvasPxSize.width > 0 && canvasPxSize.height > 0) {
                            Canvas(modifier = Modifier.fillMaxSize()) {
                                val cx = touchPt.x * size.width
                                val cy = touchPt.y * size.height
                                drawCircle(color = colors.fox.copy(alpha = 0.28f), radius = 22.dp.toPx(), center = Offset(cx, cy))
                                drawCircle(color = colors.fox, radius = 6.dp.toPx(), center = Offset(cx, cy))
                            }
                        }
                        // 画面右上角分辨率/流状态微标
                        screenSpec?.let { spec ->
                            KettuTag(
                                text = "${spec.width}×${spec.height}",
                                color = Color.White,
                                background = Color.Black.copy(alpha = 0.55f),
                                modifier = Modifier
                                    .align(Alignment.TopEnd)
                                    .padding(8.dp),
                            )
                        }
                    }
                }
                else -> {
                    selectedDevice?.let { dev ->
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Text(text = dev.name, style = KettuType.navTitle, color = colors.ink)
                                Text(
                                    text = dev.osVersion ?: dev.model ?: dev.state.name,
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                                KettuButton(
                                    text = if (dev.state == MobileDevice.State.SHUTDOWN) {
                                        KettuStrings.t("Boot & connect")
                                    } else {
                                        KettuStrings.t("Connect screen")
                                    },
                                    icon = KettuIcon.Play,
                                    onClick = { scope.launch { startWatchingDevice(dev) } },
                                )
                            }
                        }
                    }
                }
            }
        }

        // 底部硬件键栏 + 远程文本输入栏
        if (selectedDevice != null && activeDeviceId != null) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.card)
                    .border(0.5.dp, colors.line),
            ) {
                // 硬件按键条：Home / Back / Recents / Lock / Rotate / Screenshot
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 10.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val platformButtons = remember(selectedDevice.platform) {
                        MobileDeviceButton.of(selectedDevice.platform).filter {
                            it in setOf(
                                MobileDeviceButton.HOME,
                                MobileDeviceButton.BACK,
                                MobileDeviceButton.RECENTS,
                                MobileDeviceButton.LOCK,
                                MobileDeviceButton.ROTATE,
                            )
                        }
                    }
                    platformButtons.forEach { btn ->
                        DeviceHardwareButton(
                            icon = hardwareButtonIcon(btn),
                            label = hardwareButtonLabel(btn),
                            onClick = {
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                enqueueInput(MobileDeviceInput.Button(btn))
                                activeDeviceId?.let { devId ->
                                    scope.launch {
                                        delay(320)
                                        refreshScreenshotFrame(devId)
                                    }
                                }
                            },
                        )
                    }
                    DeviceHardwareButton(
                        icon = KettuIcon.Screenshot,
                        label = if (takingScreenshot) KettuStrings.t("Saving…") else KettuStrings.t("Screenshot"),
                        enabled = !takingScreenshot,
                        onClick = {
                            val devId = activeDeviceId ?: return@DeviceHardwareButton
                            takingScreenshot = true
                            scope.launch {
                                runCatching {
                                    val png = host.devices.screenshot(devId, sessionRef.sessionId)
                                    val savedName = saveScreenshotToGallery(context, selectedDevice.name, png)
                                    app.showToast(KettuStrings.tf("Saved screenshot %@", savedName))
                                }.onFailure { err ->
                                    app.showToast(err.message ?: KettuStrings.t("Screenshot failed"))
                                }
                                takingScreenshot = false
                            }
                        },
                    )
                }

                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                // 远程文本输入栏
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.subtle)
                            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                            .padding(horizontal = 11.dp, vertical = 9.dp),
                    ) {
                        if (textInput.isEmpty()) {
                            Text(
                                text = KettuStrings.t("Type text to send to device…"),
                                style = KettuType.facts,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = textInput,
                            onValueChange = { textInput = it },
                            singleLine = true,
                            textStyle = KettuType.facts.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                            keyboardActions = KeyboardActions(
                                onSend = {
                                    val text = textInput
                                    textInput = ""
                                    if (text.isNotEmpty()) {
                                        MobileDeviceFlow.textPieces(text).forEach { piece ->
                                            enqueueInput(MobileDeviceInput.Text(piece))
                                        }
                                    }
                                    enqueueInput(MobileDeviceInput.Key(MobileDeviceInput.KeyPhase.DOWN, "Enter"))
                                    enqueueInput(MobileDeviceInput.Key(MobileDeviceInput.KeyPhase.UP, "Enter"))
                                },
                            ),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    // 退格键（48dp 触控热区 + 语义标签）
                    val backspaceLabel = KettuStrings.t("Backspace")
                    Box(
                        modifier = Modifier
                            .size(48.dp)
                            .semantics {
                                contentDescription = backspaceLabel
                                role = Role.Button
                            }
                            .clip(RoundedCornerShape(10.dp))
                            .clickable {
                                enqueueInput(MobileDeviceInput.Key(MobileDeviceInput.KeyPhase.DOWN, "Backspace"))
                                enqueueInput(MobileDeviceInput.Key(MobileDeviceInput.KeyPhase.UP, "Backspace"))
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            modifier = Modifier
                                .size(36.dp)
                                .clip(RoundedCornerShape(9.dp))
                                .background(colors.subtle),
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.ArrowLeft, size = 15.dp, tint = colors.ink2)
                        }
                    }
                    // 发送文本按钮（48dp 触控热区 + 语义标签）
                    val sendTextLabel = KettuStrings.t("Send")
                    Box(
                        modifier = Modifier
                            .size(48.dp)
                            .semantics {
                                contentDescription = sendTextLabel
                                role = Role.Button
                            }
                            .clip(RoundedCornerShape(10.dp))
                            .clickable(enabled = textInput.isNotEmpty()) {
                                val text = textInput
                                textInput = ""
                                MobileDeviceFlow.textPieces(text).forEach { piece ->
                                    enqueueInput(MobileDeviceInput.Text(piece))
                                }
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            modifier = Modifier
                                .size(36.dp)
                                .clip(RoundedCornerShape(9.dp))
                                .background(if (textInput.isNotEmpty()) colors.control else colors.subtle),
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(
                                icon = KettuIcon.Send,
                                size = 15.dp,
                                tint = if (textInput.isNotEmpty()) Color.White else colors.faint,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun DeviceHardwareButton(
    icon: KettuIcon,
    label: String,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(10.dp))
            .background(colors.subtle)
            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        KettuIconView(icon = icon, size = 14.dp, tint = colors.ink)
        Text(text = label, style = KettuType.tag, color = colors.ink)
    }
}

private fun hardwareButtonIcon(button: MobileDeviceButton): KettuIcon = when (button) {
    MobileDeviceButton.HOME -> KettuIcon.Home
    MobileDeviceButton.BACK -> KettuIcon.Back
    MobileDeviceButton.RECENTS -> KettuIcon.Layers
    MobileDeviceButton.LOCK -> KettuIcon.Lock
    MobileDeviceButton.ROTATE -> KettuIcon.ScreenRotate
    MobileDeviceButton.VOLUME_DOWN -> KettuIcon.VolumeDown
    MobileDeviceButton.VOLUME_UP -> KettuIcon.VolumeUp
}

private fun hardwareButtonLabel(button: MobileDeviceButton): String = when (button) {
    MobileDeviceButton.HOME -> KettuStrings.t("Home (button)")
    MobileDeviceButton.BACK -> KettuStrings.t("Back")
    MobileDeviceButton.RECENTS -> KettuStrings.t("Recents")
    MobileDeviceButton.LOCK -> KettuStrings.t("Lock")
    MobileDeviceButton.ROTATE -> KettuStrings.t("Rotate")
    MobileDeviceButton.VOLUME_DOWN -> "Vol-"
    MobileDeviceButton.VOLUME_UP -> "Vol+"
}

private fun problemLabel(problem: MobileDeviceProblem): String = when (problem) {
    MobileDeviceProblem.XCODE_MISSING -> KettuStrings.t("Xcode is not installed on this computer")
    MobileDeviceProblem.APPLE_SILICON_REQUIRED -> KettuStrings.t("Apple Silicon Mac required for streaming")
    MobileDeviceProblem.ANDROID_SDK_MISSING -> KettuStrings.t("Android SDK / adb not found on this computer")
    MobileDeviceProblem.DEVELOPER_MODE_OFF -> KettuStrings.t("Developer Mode is off on this device")
    MobileDeviceProblem.NOT_PAIRED -> KettuStrings.t("Trust this computer on the device first")
    MobileDeviceProblem.DDI_NOT_MOUNTED -> KettuStrings.t("Developer Disk Image is not mounted")
    MobileDeviceProblem.USB_REQUIRED -> KettuStrings.t("Connect this device via USB")
    MobileDeviceProblem.IOS_27_FOR_INPUT -> KettuStrings.t("Touch input requires a newer iOS version")
    MobileDeviceProblem.RUNNER_UNSIGNED -> KettuStrings.t("Device runner app is not signed")
    MobileDeviceProblem.RUNNER_UNTRUSTED -> KettuStrings.t("Trust the runner certificate on the device")
    MobileDeviceProblem.UI_AUTOMATION_OFF -> KettuStrings.t("Enable UI Automation in Developer settings")
    MobileDeviceProblem.USB_DEBUGGING_UNAUTHORIZED -> KettuStrings.t("Allow USB debugging on the device")
    MobileDeviceProblem.OFFLINE -> KettuStrings.t("Device is offline")
}

/** 将设备 PNG 截图保存到系统相册（Android 10+ MediaStore）或应用 Pictures 目录。 */
private suspend fun saveScreenshotToGallery(context: Context, deviceName: String, png: ByteArray): String =
    withContext(Dispatchers.IO) {
        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val safeName = deviceName.replace(Regex("[^A-Za-z0-9_-]"), "_").take(24)
        val fileName = "Kettu_${safeName}_$stamp.png"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Tutti")
            }
            val uri = context.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            if (uri != null) {
                context.contentResolver.openOutputStream(uri)?.use { it.write(png) }
                return@withContext fileName
            }
        }
        val dir = context.getExternalFilesDir(Environment.DIRECTORY_PICTURES) ?: context.filesDir
        val outFile = File(dir, fileName)
        outFile.writeBytes(png)
        fileName
    }
