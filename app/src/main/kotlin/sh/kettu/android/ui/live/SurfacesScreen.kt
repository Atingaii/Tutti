package cn.sparkon.tutti.ui.live

import android.Manifest
import android.content.Context
import android.content.ContextWrapper
import android.graphics.BitmapFactory
import android.graphics.SurfaceTexture
import android.view.Surface
import android.view.TextureView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.system.AppLockFailure
import cn.sparkon.tutti.system.BiometricHelper
import cn.sparkon.tutti.system.openDeviceSecuritySettings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import androidx.compose.ui.graphics.toArgb
import cn.sparkon.tutti.theme.LocalActiveThemeFonts
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.AllowLandscapeEffect
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.rememberImeVisibleState
import cn.sparkon.tutti.ui.devices.DeviceVideoDecoder
import cn.sparkon.tutti.ui.main.LocalTerminalHardwareTypingState
import cn.sparkon.tutti.ui.main.RegisterTabletWorkbenchHeader
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import cn.sparkon.tutti.ui.main.TabletWorkbenchHeaderAction
import cn.sparkon.tutti.ui.terminal.TERMINAL_CTRL_C
import cn.sparkon.tutti.ui.terminal.TERMINAL_ENTER
import cn.sparkon.tutti.ui.terminal.TerminalCanvasView
import cn.sparkon.tutti.ui.terminal.TerminalGridSize
import cn.sparkon.tutti.ui.terminal.TerminalHardwareKeyController
import cn.sparkon.tutti.ui.terminal.TerminalHiddenImeField
import cn.sparkon.tutti.ui.terminal.TerminalImeInputController
import cn.sparkon.tutti.ui.terminal.applyStickyModifiers
import sh.kettu.kit.client.revokeTerminalAccess
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.model.MobileDevice
import sh.kettu.kit.model.MobileDeviceAcks
import sh.kettu.kit.model.MobileDeviceButton
import sh.kettu.kit.model.MobileDeviceCodec
import sh.kettu.kit.model.MobileDeviceEvent
import sh.kettu.kit.model.MobileDeviceFrame
import sh.kettu.kit.model.MobileDeviceFrameGate
import sh.kettu.kit.model.MobileDeviceInput
import sh.kettu.kit.model.MobileDeviceInputQueue
import sh.kettu.kit.model.MobileDeviceProblem
import sh.kettu.kit.model.MobileDeviceScreen
import sh.kettu.kit.model.MobileDeviceStreamState
import sh.kettu.kit.model.SurfaceControl
import sh.kettu.kit.model.TerminalEvent
import sh.kettu.kit.model.TerminalInfo
import sh.kettu.kit.terminal.TerminalEmulator
import sh.kettu.kit.terminal.TerminalStreamCoordinator
import sh.kettu.kit.terminal.TerminalSurfaceTracker
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

// ============================================================================
// Unified "Terminals and devices" Live Surfaces Page (D4 / `g6-live`)
// (1:1 parity with iOS PR #222 SurfacesPage + DeviceScreenView)
// ============================================================================

private val LiveTermBg = Color(0xFF0E1015)
private val LiveTermSurface = Color(0xFF171A21)
private val LiveTermLine = Color(0xFF282D38)
private val LiveTermFg = Color(0xFFE6EAF0)
private val LiveTermMuted = Color(0xFF8B94A6)

/** Initial surface preference when opening the unified `Terminals and devices` screen. */
enum class SurfaceInitialFocus {
    Terminal,
    Device,
}

private sealed class ActiveSurfaceTab {
    data class Terminal(val id: String) : ActiveSurfaceTab()
    data class Device(val id: String) : ActiveSurfaceTab()
}

/**
 * Merged `Terminals and devices` live surface screen:
 * - Single `.ptabs` tab bar hosting session terminals & open devices with unified 3x3 [TurnDots]
 *   markers (orange = agent using, purple = asks you, sky-blue icon = you took over).
 * - Terminal surface without legacy bottom command input bar or `A-/A+/clear` chrome: direct
 *   keyboard input + compact special keys (`esc tab ctrl alt ← ↓ ↑ →`), biometric lock overlay,
 *   password prompt strip, exited restart bar, and bottom [SurfaceOperatorCard].
 * - Device surface with hardware MediaCodec H.264/HEVC stream + screenshot fallback, outer control
 *   halo, tap-guard bubble, hardware keys modal sheet, setup checklist, IME text bar, and
 *   separated `Stop` + `Take over` / `Hand back` [SurfaceOperatorCard].
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SurfacesPanelScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    onBack: () -> Unit,
    initialFocus: SurfaceInitialFocus = SurfaceInitialFocus.Terminal,
    initialTerminalId: String? = null,
    embedded: Boolean = false,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val haptic = LocalHapticFeedback.current
    val keyboardController = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    val rootView = LocalView.current
    val terminalHardwareTypingState = LocalTerminalHardwareTypingState.current
    val imeOpen by rememberImeVisibleState()
    val scope = rememberCoroutineScope()

    val hostUi by host.state.collectAsState()
    val session = remember(host.id, sessionRef.sessionId) { host.sessionModel(sessionRef.sessionId) }
    val sessionSummary = remember(hostUi.sessions, sessionRef.sessionId) {
        hostUi.sessions.firstOrNull { it.id == sessionRef.sessionId }
    }
    val projectPath = sessionSummary?.folder
        ?: remember(session, sessionSummary) { session.state.value.sessionView?.projectPath }
        ?: hostUi.projects.firstOrNull()?.path.orEmpty()
    val agentName = remember(sessionSummary?.agentId, hostUi.agents) {
        hostUi.agentName(sessionSummary?.agentId)
    }
    val subtitle = remember(projectPath, hostUi.name) {
        if (projectPath.isNotEmpty()) hostUi.projectName(projectPath) else hostUi.name
    }

    // ---- Shared selection & menus ----
    var activeTab by remember(host.id, sessionRef.sessionId, initialTerminalId) { mutableStateOf<ActiveSurfaceTab?>(null) }
    var addMenuOpen by remember { mutableStateOf(false) }
    var moreMenuOpen by remember { mutableStateOf(false) }
    var pendingLegacyScreenshot by remember { mutableStateOf<Pair<String, ByteArray>?>(null) }
    val legacyStoragePermissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        val pending = pendingLegacyScreenshot
        pendingLegacyScreenshot = null
        if (!granted) {
            app.showToast(KettuStrings.t("Storage permission denied. Screenshot not saved."))
            return@rememberLauncherForActivityResult
        }
        if (pending != null) {
            scope.launch {
                val result = withContext(Dispatchers.IO) {
                    saveDeviceScreenshotToGallery(context, pending.first, pending.second)
                }
                when (result) {
                    ScreenshotSaveResult.Saved -> app.showToast(KettuStrings.t("Screenshot saved to Photos"))
                    ScreenshotSaveResult.NeedsLegacyStoragePermission ->
                        app.showToast(KettuStrings.t("Storage permission denied. Screenshot not saved."))
                    is ScreenshotSaveResult.Failed ->
                        app.showToast(result.message.ifBlank { KettuStrings.t("Screenshot failed") })
                }
            }
        }
    }

    // ---- Terminal state ----
    var terminalLocked by remember { mutableStateOf(app.lock.isTerminalLocked()) }
    var terminalLockFailure by remember { mutableStateOf<AppLockFailure?>(null) }
    val terminalLifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(terminalLifecycleOwner, context) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME &&
                terminalLockFailure?.needsDeviceSetup == true &&
                BiometricHelper.isAvailable(context)
            ) {
                terminalLockFailure = null
            }
        }
        terminalLifecycleOwner.lifecycle.addObserver(observer)
        onDispose { terminalLifecycleOwner.lifecycle.removeObserver(observer) }
    }
    val terminalSurface = remember(host.id, projectPath) { TerminalSurfaceTracker() }
    val termTabsState = terminalSurface.tabs
    var terminals by remember(host.id, projectPath) { mutableStateOf<List<TerminalInfo>>(emptyList()) }
    var staleTerminalIds by remember(host.id, projectPath) { mutableStateOf<Set<String>>(emptySet()) }
    val flushJobs = remember(host.id, projectPath) { HashMap<String, Job>() }
    val terminalReopenMutex = remember(host.id, projectPath) { Mutex() }
    val screenRevisions = remember(host.id) { mutableStateMapOf<String, Int>() }
    val scrollOffsets = remember(host.id) { mutableStateMapOf<String, Int>() }
    var viewportGridSize by remember(host.id) { mutableStateOf<TerminalGridSize?>(null) }
    var resizeJob by remember(host.id) { mutableStateOf<Job?>(null) }
    var ctrlSticky by remember { mutableStateOf(false) }
    var shiftSticky by remember { mutableStateOf(false) }
    var altSticky by remember { mutableStateOf(false) }
    var renamingTerminal by remember { mutableStateOf<TerminalInfo?>(null) }
    var renameDraft by remember { mutableStateOf("") }
    val terminalFocusRequester = remember { FocusRequester() }
    val terminalHardwareFocusRequester = remember { FocusRequester() }
    var terminalImeFocused by remember { mutableStateOf(false) }
    var terminalHardwareFocused by remember { mutableStateOf(false) }
    val hardwareKeyController = remember { TerminalHardwareKeyController() }

    // ---- Device state ----
    var allDevices by remember(host.id) { mutableStateOf<List<MobileDevice>>(emptyList()) }
    val sessionDevices = remember(allDevices, sessionRef.sessionId) {
        allDevices.filter { it.sessionId == sessionRef.sessionId }
    }
    var deviceScreen by remember(host.id) { mutableStateOf<MobileDeviceScreen?>(null) }
    var deviceStreamState by remember(host.id) { mutableStateOf(MobileDeviceStreamState.STOPPED) }
    var deviceStreamError by remember(host.id) { mutableStateOf<String?>(null) }
    var deviceBitmap by remember(host.id) { mutableStateOf<ImageBitmap?>(null) }
    var hardwareReady by remember(host.id) { mutableStateOf(false) }
    var hardwareUnavailable by remember(host.id) { mutableStateOf(false) }
    var deviceSurfaceSize by remember(host.id) { mutableStateOf(IntSize.Zero) }
    var showHardwareKeysSheet by remember { mutableStateOf(false) }
    var showDeviceTypeBar by remember { mutableStateOf(false) }
    var deviceTypeDraft by remember { mutableStateOf("") }
    var deviceAppearance by remember(host.id) { mutableStateOf<String?>(null) }
    var deviceActionBusy by remember { mutableStateOf(false) }
    var localDeviceTakenOver by remember(host.id) { mutableStateOf<String?>(null) }
    var showTapGuard by remember { mutableStateOf(false) }

    val frameGate = remember(host.id) { MobileDeviceFrameGate() }
    val frameAcks = remember(host.id) { MobileDeviceAcks() }
    val inputQueue = remember(host.id) { MobileDeviceInputQueue() }
    var inputFlushJob by remember(host.id) { mutableStateOf<Job?>(null) }

    val videoDecoder = remember(host.id) {
        DeviceVideoDecoder(
            onHardwareFrameRendered = { _, _ -> hardwareReady = true },
            onDecoderUnavailable = {
                hardwareReady = false
                hardwareUnavailable = true
            },
        )
    }

    var loading by remember(host.id, sessionRef.sessionId) { mutableStateOf(true) }

    LaunchedEffect(showTapGuard) {
        if (showTapGuard) {
            delay(2200)
            showTapGuard = false
        }
    }

    fun coordinatorOf(id: String): TerminalStreamCoordinator {
        val g = viewportGridSize
        return terminalSurface.coordinatorOf(
            id = id,
            initialCols = g?.cols ?: TerminalEmulator.DEFAULT_COLS,
            initialRows = g?.rows ?: TerminalEmulator.DEFAULT_ROWS,
        )
    }

    fun cancelAllTerminalFlushes() {
        flushJobs.values.forEach { it.cancel() }
        flushJobs.clear()
    }

    fun handleTerminalRpcFailure(err: Throwable) {
        if ((err as? HostRpcException)?.code == "host_restarted") {
            cancelAllTerminalFlushes()
            terminalSurface.onPortEnded()
        }
    }

    fun bumpRevision(id: String) {
        screenRevisions[id] = (screenRevisions[id] ?: 0) + 1
    }

    fun scheduleFlush(id: String) {
        if (flushJobs[id]?.isActive == true) return
        flushJobs[id] = scope.launch {
            delay(TerminalStreamCoordinator.OUTPUT_BATCH_MS)
            val res = coordinatorOf(id).flushPending()
            if (res.publishFrame) bumpRevision(id)
            if (res.ackChars > 0) {
                runCatching { host.terminals.ack(id, res.ackChars) }
                    .onFailure { handleTerminalRpcFailure(it) }
            }
            if (res.syncFallbackDelayMs > 0L) {
                delay(res.syncFallbackDelayMs)
                val fallback = coordinatorOf(id).flushPending()
                if (fallback.publishFrame) bumpRevision(id)
                if (fallback.ackChars > 0) {
                    runCatching { host.terminals.ack(id, fallback.ackChars) }
                        .onFailure { handleTerminalRpcFailure(it) }
                }
            }
        }
    }

    fun publishTerminals() {
        terminals = termTabsState.terminals
        staleTerminalIds = termTabsState.stale
    }

    suspend fun reopenTerminalsIfNeeded() {
        if (!terminalSurface.portEnded) return
        terminalReopenMutex.withLock {
            if (!terminalSurface.portEnded) return
            terminalSurface.beginPortReopen()
            try {
                val listedTerms = host.terminals.list(projectPath.takeIf { it.isNotEmpty() })
                termTabsState.listed(listedTerms)
                publishTerminals()
            } catch (err: CancellationException) {
                terminalSurface.onPortEnded()
                throw err
            } catch (_: Throwable) {
                terminalSurface.onPortEnded()
            }
        }
    }

    suspend fun attachTerminal(id: String, forceReattach: Boolean = false) {
        val coord = coordinatorOf(id)
        val gen = if (forceReattach) coord.beginReattach() else coord.tryBeginAttach() ?: return
        try {
            val replay = host.terminals.attach(id)
            val res = coord.completeAttach(gen, replay.text, replay.place)
            if (res.publishFrame) bumpRevision(id)
            if (res.ackChars > 0) {
                runCatching { host.terminals.ack(id, res.ackChars) }
                    .onFailure { handleTerminalRpcFailure(it) }
            }
            viewportGridSize?.let { g ->
                coord.resizeLocal(g.cols, g.rows)
                if (coord.needsRemoteResize(g.cols, g.rows)) {
                    coord.markRemoteResizeSent(g.cols, g.rows)
                    runCatching { host.terminals.resize(id, g.cols, g.rows) }
                        .onFailure { err ->
                            coord.invalidateRemoteResize(g.cols, g.rows)
                            handleTerminalRpcFailure(err)
                        }
                }
            }
        } catch (err: CancellationException) {
            coord.failAttach(gen, retryable = true)
            throw err
        } catch (err: Throwable) {
            if ((err as? HostRpcException)?.code == "host_restarted") {
                coord.failAttach(gen, retryable = true)
                handleTerminalRpcFailure(err)
            } else {
                coord.failAttach(gen)
                termTabsState.markStale(id)
                publishTerminals()
            }
        }
    }

    fun closeTerminal(term: TerminalInfo, selectFallback: Boolean) {
        scope.launch {
            if (term.id !in termTabsState.stale) {
                reopenTerminalsIfNeeded()
                runCatching { host.terminals.kill(term.id) }
                    .onFailure { handleTerminalRpcFailure(it) }
            }
            flushJobs.remove(term.id)?.cancel()
            terminalSurface.remove(term.id)
            screenRevisions.remove(term.id)
            scrollOffsets.remove(term.id)
            publishTerminals()
            if (selectFallback) {
                activeTab = terminals.firstOrNull()?.let { ActiveSurfaceTab.Terminal(it.id) }
                    ?: sessionDevices.firstOrNull()?.let { ActiveSurfaceTab.Device(it.id) }
            }
        }
    }

    suspend fun refreshAll() {
        loading = terminals.isEmpty() && sessionDevices.isEmpty()
        runCatching {
            val listedTerms = host.terminals.list(projectPath.takeIf { it.isNotEmpty() })
            termTabsState.listed(listedTerms)
            publishTerminals()
        }.onFailure { handleTerminalRpcFailure(it) }
        runCatching {
            allDevices = host.devices.list()
        }
        // Choose initial active surface according to initialFocus
        val cur = activeTab
        val curValid = when (cur) {
            is ActiveSurfaceTab.Terminal -> terminals.any { it.id == cur.id }
            is ActiveSurfaceTab.Device -> sessionDevices.any { it.id == cur.id }
            null -> false
        }
        val asked = initialTerminalId?.takeIf { id -> cur == null && terminals.any { it.id == id } }
        if (asked != null) {
            activeTab = ActiveSurfaceTab.Terminal(asked)
        } else if (!curValid) {
            activeTab = when (initialFocus) {
                SurfaceInitialFocus.Device -> {
                    sessionDevices.firstOrNull()?.let { ActiveSurfaceTab.Device(it.id) }
                        ?: terminals.firstOrNull()?.let { ActiveSurfaceTab.Terminal(it.id) }
                }
                SurfaceInitialFocus.Terminal -> {
                    terminals.firstOrNull()?.let { ActiveSurfaceTab.Terminal(it.id) }
                        ?: sessionDevices.firstOrNull()?.let { ActiveSurfaceTab.Device(it.id) }
                }
            }
        }
        loading = false
    }

    val deviceListWatchToken = remember(host.id) { UUID.randomUUID() }
    DisposableEffect(host.id, deviceListWatchToken) {
        host.deviceListWatcher.retain(deviceListWatchToken)
        onDispose {
            host.deviceListWatcher.release(deviceListWatchToken)
        }
    }

    LaunchedEffect(host.id, sessionRef.sessionId, initialTerminalId, projectPath, hostUi.connectionEpoch) {
        cancelAllTerminalFlushes()
        terminalSurface.onReconnected()
        refreshAll()
        val activeId = (activeTab as? ActiveSurfaceTab.Terminal)?.id
        if (activeId != null && activeId !in termTabsState.stale) {
            attachTerminal(activeId)
        }
    }

    // Consume host `terminals.restarted` notices so affected terminals end at once and coordinators
    // reset `replayed` to re-attach on next use.
    LaunchedEffect(host.id, projectPath) {
        host.terminalsRestarted.collect { ids ->
            cancelAllTerminalFlushes()
            terminalSurface.onTerminalsRestarted(ids)
            publishTerminals()
        }
    }

    // Listen to live terminal & device events from host channel
    LaunchedEffect(host.id, sessionRef.sessionId, projectPath) {
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            val type = obj.str("type") ?: raw.name
            when {
                type.startsWith("terminal.") -> {
                    when (val ev = runCatching { TerminalEvent.fromJson(obj) }.getOrNull()) {
                        is TerminalEvent.Data -> {
                            if (coordinatorOf(ev.id).enqueueData(ev.data, raw.order)) {
                                scheduleFlush(ev.id)
                            }
                        }
                        is TerminalEvent.Replay -> {
                            coordinatorOf(ev.id).applyReplay(ev.replay, raw.order)
                            bumpRevision(ev.id)
                        }
                        is TerminalEvent.Info -> {
                            if (projectPath.isEmpty() || ev.info.projectPath == projectPath) {
                                termTabsState.upsert(ev.info)
                                publishTerminals()
                            }
                        }
                        is TerminalEvent.Removed -> {
                            termTabsState.markStale(ev.id)
                            publishTerminals()
                        }
                        else -> Unit
                    }
                }
                MobileDeviceEvent.isDeviceEvent(type) -> {
                    when (val ev = runCatching { MobileDeviceEvent.fromJson(obj) }.getOrNull()) {
                        is MobileDeviceEvent.Changed -> {
                            allDevices = ev.devices
                        }
                        is MobileDeviceEvent.Restarted -> {
                            scope.launch {
                                runCatching { allDevices = host.devices.list() }
                            }
                        }
                        is MobileDeviceEvent.Screen -> {
                            val activeDev = (activeTab as? ActiveSurfaceTab.Device)?.id
                            if (ev.deviceId == activeDev) {
                                deviceScreen = ev.screen
                                videoDecoder.updateScreenHint(ev.screen.width, ev.screen.height)
                            }
                        }
                        is MobileDeviceEvent.Stream -> {
                            val activeDev = (activeTab as? ActiveSurfaceTab.Device)?.id
                            if (ev.deviceId == activeDev) {
                                deviceStreamState = ev.state
                                deviceStreamError = ev.error
                            }
                        }
                        is MobileDeviceEvent.Frame -> {
                            val activeDev = (activeTab as? ActiveSurfaceTab.Device)?.id
                            if (ev.frame.deviceId == activeDev) {
                                val f = ev.frame
                                when (frameGate.admit(f.kind)) {
                                    MobileDeviceFrameGate.Step.CONFIGURE -> {
                                        val codecHint = deviceScreen?.codec?.let { MobileDeviceCodec.fromWebCodecs(it) }
                                        videoDecoder.configure(f.data, codecHint)
                                    }
                                    MobileDeviceFrameGate.Step.DECODE -> {
                                        videoDecoder.decodeFrame(f.data, f.kind == MobileDeviceFrame.Kind.KEY) {
                                            if (frameAcks.done(f.seq)) {
                                                scope.launch {
                                                    val ackSeq = frameAcks.take() ?: return@launch
                                                    runCatching { host.devices.ack(f.deviceId, sessionRef.sessionId, ackSeq) }
                                                }
                                            }
                                        }
                                    }
                                    MobileDeviceFrameGate.Step.SEED,
                                    MobileDeviceFrameGate.Step.SKIP,
                                    -> Unit
                                }
                            }
                        }
                        else -> Unit
                    }
                }
            }
        }
    }

    // Attach to selected terminal
    val activeTerminalId = (activeTab as? ActiveSurfaceTab.Terminal)?.id
    val activeTerminal = remember(terminals, activeTerminalId) {
        terminals.firstOrNull { it.id == activeTerminalId }
    }
    val activeTerminalStale = activeTerminalId != null && activeTerminalId in staleTerminalIds
    LaunchedEffect(activeTerminalId, activeTerminalStale) {
        if (activeTerminalId != null && !activeTerminalStale) {
            reopenTerminalsIfNeeded()
            if (activeTerminalId !in termTabsState.stale) {
                attachTerminal(activeTerminalId)
            }
        }
    }

    // Watch/unwatch selected device + fallback screenshot polling if hardware video isn't streaming yet
    val activeDeviceId = (activeTab as? ActiveSurfaceTab.Device)?.id
    val activeDevice = remember(sessionDevices, allDevices, activeDeviceId) {
        sessionDevices.firstOrNull { it.id == activeDeviceId }
            ?: allDevices.firstOrNull { it.id == activeDeviceId }
    }

    DisposableEffect(host.id) {
        onDispose {
            videoDecoder.release()
        }
    }

    LaunchedEffect(activeDeviceId, host.id, sessionRef.sessionId) {
        val devId = activeDeviceId ?: return@LaunchedEffect
        hardwareReady = false
        hardwareUnavailable = false
        deviceBitmap = null
        deviceStreamError = null
        deviceStreamState = MobileDeviceStreamState.STARTING
        videoDecoder.reset()
        frameGate.lost()
        frameAcks.reset()

        runCatchingActive {
            val scr = host.devices.watch(devId, sessionRef.sessionId)
            deviceScreen = scr
            if (scr != null) {
                videoDecoder.updateScreenHint(scr.width, scr.height)
            }
            deviceAppearance = runCatchingActive { host.devices.appearance(devId, sessionRef.sessionId) }.getOrNull()
        }.onFailure { err ->
            deviceStreamState = MobileDeviceStreamState.ERROR
            deviceStreamError = err.message
        }

        // Screenshot fallback loop while hardware MediaCodec frames are not arriving
        val pollJob = launch {
            while (isActive) {
                val recentHw = System.currentTimeMillis() - videoDecoder.lastRenderedTimestampMs() < 2500L
                if (!recentHw) {
                    runCatchingActive { host.devices.screenshot(devId, sessionRef.sessionId) }
                        .onSuccess { png ->
                            val bmp = withContext(Dispatchers.Default) {
                                BitmapFactory.decodeByteArray(png, 0, png.size)?.asImageBitmap()
                            }
                            if (bmp != null) {
                                deviceBitmap = bmp
                                deviceStreamState = MobileDeviceStreamState.LIVE
                            }
                        }
                }
                delay(if (hardwareUnavailable) 700L else 1200L)
            }
        }
        try {
            kotlinx.coroutines.awaitCancellation()
        } finally {
            pollJob.cancel()
            runCatching { host.devices.unwatch(devId, sessionRef.sessionId) }
        }
    }

    fun showTerminalKeyboard() {
        runCatching { terminalFocusRequester.requestFocus() }
        keyboardController?.show()
    }

    fun dismissTerminalImeFocus(canTypeNow: Boolean) {
        if (canTypeNow) {
            // Move focus off the hidden text field to the non-IME terminal viewport so switching
            // terminals does not restart an IME session while hardware keyboards keep typing.
            val moved = runCatching {
                terminalHardwareFocusRequester.requestFocus()
                true
            }.getOrDefault(false)
            if (!moved && terminalImeFocused) {
                focusManager.clearFocus()
            }
        } else if (terminalImeFocused) {
            focusManager.clearFocus()
        }
    }

    fun hideTerminalKeyboard(canTypeNow: Boolean) {
        keyboardController?.hide()
        if (terminalImeFocused) {
            dismissTerminalImeFocus(canTypeNow)
        }
    }

    fun sendTerminalBytes(raw: String) {
        val term = activeTerminal ?: return
        val transformed = applyStickyModifiers(
            input = raw,
            ctrl = ctrlSticky,
            alt = altSticky,
            shift = shiftSticky,
        )
        ctrlSticky = false
        shiftSticky = false
        altSticky = false
        scope.launch {
            if (terminalSurface.portEnded) {
                reopenTerminalsIfNeeded()
                if (term.id in termTabsState.stale) return@launch
                attachTerminal(term.id)
                if (term.id in termTabsState.stale) return@launch
            }
            runCatching { host.terminals.input(term.id, transformed) }
                .onFailure { handleTerminalRpcFailure(it) }
        }
    }

    fun sendTerminalRawImmediate(raw: String) {
        val term = activeTerminal ?: return
        ctrlSticky = false
        shiftSticky = false
        altSticky = false
        scope.launch {
            if (terminalSurface.portEnded) {
                reopenTerminalsIfNeeded()
                if (term.id in termTabsState.stale) return@launch
                attachTerminal(term.id)
                if (term.id in termTabsState.stale) return@launch
            }
            runCatching { host.terminals.input(term.id, raw) }
                .onFailure { handleTerminalRpcFailure(it) }
        }
    }

    fun enqueueDeviceInput(devId: String, input: MobileDeviceInput) {
        inputQueue.add(input)
        if (inputFlushJob?.isActive == true) return
        inputFlushJob = scope.launch {
            while (true) {
                val next = inputQueue.next() ?: break
                runCatching { host.devices.input(devId, sessionRef.sessionId, next) }
            }
        }
    }

    fun terminalControlState(term: TerminalInfo): SurfaceControlState = when (term.control) {
        is SurfaceControl.Agent -> SurfaceControlState.AGENT
        SurfaceControl.Asks -> SurfaceControlState.ASKS
        is SurfaceControl.You -> SurfaceControlState.YOU
        else -> if (term.waiting == "password" || term.agentAsks == true) SurfaceControlState.ASKS else SurfaceControlState.IDLE
    }

    fun deviceControlState(dev: MobileDevice): SurfaceControlState {
        if (dev.id == localDeviceTakenOver) return SurfaceControlState.YOU
        val op = dev.operatedBy ?: return SurfaceControlState.IDLE
        return if (op.user) SurfaceControlState.YOU else SurfaceControlState.AGENT
    }

    AllowLandscapeEffect(enabled = activeDevice != null)

    val activeTerminalCanType = activeTerminal != null &&
        !terminalLocked &&
        terminalControlState(activeTerminal) != SurfaceControlState.AGENT &&
        activeTerminal.id !in staleTerminalIds &&
        activeTerminal.exitCode == null

    // Dismissing the soft keyboard with Back or the system IME button must also clear focus from
    // the hidden input field, matching the toolbar hide button.
    var wasImeOpen by remember { mutableStateOf(false) }
    LaunchedEffect(imeOpen) {
        if (wasImeOpen && !imeOpen && terminalImeFocused) {
            dismissTerminalImeFocus(activeTerminalCanType)
        }
        wasImeOpen = imeOpen
    }

    // Keep the non-IME terminal viewport focused when no text editor has focus so hardware
    // keyboards can type immediately without popping up the soft keyboard.
    LaunchedEffect(
        activeTerminalId,
        activeTerminalCanType,
        embedded,
        renamingTerminal != null,
        addMenuOpen,
        moreMenuOpen,
    ) {
        hardwareKeyController.reset()
        if (activeTerminalCanType &&
            !terminalImeFocused &&
            !terminalHardwareFocused &&
            renamingTerminal == null &&
            !addMenuOpen &&
            !moreMenuOpen
        ) {
            val otherEditorFocused = rootView.rootView.findFocus()?.onCheckIsTextEditor() == true
            if (!embedded || !otherEditorFocused) {
                runCatching { terminalHardwareFocusRequester.requestFocus() }
            }
        }
    }

    val hardwareTypingActive = activeTerminalCanType && terminalHardwareFocused && !terminalImeFocused
    DisposableEffect(terminalHardwareTypingState, hardwareTypingActive) {
        terminalHardwareTypingState?.set(hardwareTypingActive)
        onDispose {
            terminalHardwareTypingState?.set(false)
        }
    }

    val addSurfaceDropdownMenu: @Composable () -> Unit = {
        SurfacesAddDropdownMenu(
            expanded = addMenuOpen,
            hostName = hostUi.name,
            allDevices = allDevices,
            sessionId = sessionRef.sessionId,
            onDismiss = { addMenuOpen = false },
            onNewTerminal = {
                addMenuOpen = false
                scope.launch {
                    runCatching {
                        reopenTerminalsIfNeeded()
                        val g = viewportGridSize
                        val created = host.terminals.create(
                            projectPath = projectPath,
                            cols = g?.cols ?: TerminalEmulator.DEFAULT_COLS,
                            rows = g?.rows ?: TerminalEmulator.DEFAULT_ROWS,
                            sessionId = sessionRef.sessionId,
                        )
                        termTabsState.upsert(created)
                        publishTerminals()
                        activeTab = ActiveSurfaceTab.Terminal(created.id)
                    }.onFailure { err ->
                        handleTerminalRpcFailure(err)
                        app.showToast(err.message ?: KettuStrings.t("Couldn't open terminal"))
                    }
                }
            },
            onSelectDevice = { dev, openedHere ->
                addMenuOpen = false
                scope.launch {
                    if (openedHere) {
                        activeTab = ActiveSurfaceTab.Device(dev.id)
                    } else {
                        runCatching {
                            val opened = host.devices.open(dev.id, sessionRef.sessionId)
                            allDevices = host.devices.list()
                            activeTab = ActiveSurfaceTab.Device(opened.id)
                        }.onFailure { err ->
                            app.showToast(err.message ?: KettuStrings.t("Couldn't open device"))
                        }
                    }
                }
            },
        )
    }

    val moreSurfaceDropdownMenu: @Composable () -> Unit = {
        SurfacesMoreDropdownMenu(
            expanded = moreMenuOpen,
            activeTerminal = activeTerminal,
            activeDevice = activeDevice,
            agentName = agentName,
            deviceAppearance = deviceAppearance,
            onDismiss = { moreMenuOpen = false },
            onRenameTerminal = { term ->
                moreMenuOpen = false
                renamingTerminal = term
                renameDraft = term.givenName.orEmpty()
            },
            onRevokeTerminalAgent = { term ->
                moreMenuOpen = false
                scope.launch {
                    runCatching { host.client.revokeTerminalAccess(sessionRef.sessionId, term.id) }
                }
            },
            onCloseTerminal = { term ->
                moreMenuOpen = false
                closeTerminal(term, selectFallback = true)
            },
            onScreenshotDevice = { dev ->
                moreMenuOpen = false
                scope.launch {
                    runCatching {
                        val png = host.devices.screenshot(dev.id, sessionRef.sessionId)
                        withContext(Dispatchers.IO) {
                            saveDeviceScreenshotToGallery(context, dev.name, png)
                        } to png
                    }.onSuccess { (result, png) ->
                        when (result) {
                            ScreenshotSaveResult.Saved -> {
                                app.showToast(KettuStrings.t("Screenshot saved to Photos"))
                            }
                            ScreenshotSaveResult.NeedsLegacyStoragePermission -> {
                                pendingLegacyScreenshot = dev.name to png
                                legacyStoragePermissionLauncher.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE)
                            }
                            is ScreenshotSaveResult.Failed -> {
                                app.showToast(result.message.ifBlank { KettuStrings.t("Screenshot failed") })
                            }
                        }
                    }.onFailure { err ->
                        app.showToast(err.message ?: KettuStrings.t("Screenshot failed"))
                    }
                }
            },
            onToggleDeviceTypeBar = {
                moreMenuOpen = false
                showDeviceTypeBar = !showDeviceTypeBar
            },
            onOpenHardwareKeys = {
                moreMenuOpen = false
                showHardwareKeysSheet = true
            },
            onToggleDeviceAppearance = { dev, nextDark ->
                moreMenuOpen = false
                scope.launch {
                    runCatching {
                        host.devices.setAppearance(dev.id, sessionRef.sessionId, dark = nextDark)
                        deviceAppearance = if (nextDark) "dark" else "light"
                    }
                }
            },
            onCloseDevice = { dev, shutdown ->
                moreMenuOpen = false
                scope.launch {
                    runCatching {
                        host.devices.close(dev.id, sessionRef.sessionId, shutdown = shutdown)
                        allDevices = host.devices.list()
                        activeTab = terminals.firstOrNull()?.let { ActiveSurfaceTab.Terminal(it.id) }
                    }
                }
            },
        )
    }

    val addMenuState = rememberUpdatedState(addSurfaceDropdownMenu)
    val moreMenuState = rememberUpdatedState(moreSurfaceDropdownMenu)
    val stableAddMenu: @Composable () -> Unit = remember { { if (addMenuOpen) addMenuState.value() } }
    val stableMoreMenu: @Composable () -> Unit = remember { { if (moreMenuOpen) moreMenuState.value() } }
    val hasActiveSurface = activeTerminal != null || activeDevice != null
    val addLabel = KettuStrings.t("Add")
    val moreLabel = KettuStrings.t("More")
    val embeddedHeaderActions = remember(hasActiveSurface, addLabel, moreLabel) {
        buildList {
            add(
                TabletWorkbenchHeaderAction(
                    id = "surfaces_add",
                    icon = KettuIcon.Plus,
                    contentDescription = addLabel,
                    onClick = { addMenuOpen = true },
                    menuContent = stableAddMenu,
                ),
            )
            if (hasActiveSurface) {
                add(
                    TabletWorkbenchHeaderAction(
                        id = "surfaces_more",
                        icon = KettuIcon.More,
                        contentDescription = moreLabel,
                        onClick = { moreMenuOpen = true },
                        menuContent = stableMoreMenu,
                    ),
                )
            }
        }
    }

    RegisterTabletWorkbenchHeader(
        enabled = embedded,
        subtitle = subtitle,
        actions = embeddedHeaderActions,
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding()
            .imePadding(),
    ) {
        if (!embedded) {
            SecondaryTopBar(
                title = KettuStrings.t("Terminals and devices"),
                subtitle = subtitle,
                onBack = onBack,
                trailing = {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        // `+` Add surface menu: New terminal + Devices on <Host>
                        Box {
                            Box(
                                modifier = Modifier
                                    .size(34.dp)
                                    .clip(CircleShape)
                                    .background(colors.card)
                                    .border(0.5.dp, colors.line, CircleShape)
                                    .clickable { addMenuOpen = true },
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.Plus, size = 16.dp, tint = colors.ink)
                            }
                            addSurfaceDropdownMenu()
                        }

                        // `•••` contextual menu for the active surface
                        if (hasActiveSurface) {
                            Box {
                                Box(
                                    modifier = Modifier
                                        .size(34.dp)
                                        .clip(CircleShape)
                                        .background(colors.card)
                                        .border(0.5.dp, colors.line, CircleShape)
                                        .clickable { moreMenuOpen = true },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(icon = KettuIcon.More, size = 17.dp, tint = colors.ink)
                                }
                                moreSurfaceDropdownMenu()
                            }
                        }
                    }
                },
            )
        }

        // Unified `.ptabs` horizontal strip showing ALL terminals + open session devices
        if (terminals.isNotEmpty() || sessionDevices.isNotEmpty()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.app)
                    .horizontalScroll(rememberScrollState())
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                terminals.forEach { term ->
                    val selected = activeTerminal?.id == term.id
                    SurfaceTabPill(
                        label = term.name,
                        selected = selected,
                        control = terminalControlState(term),
                        kindIcon = KettuIcon.Terminal,
                        onClick = { activeTab = ActiveSurfaceTab.Terminal(term.id) },
                        onClose = {
                            closeTerminal(term, selectFallback = selected)
                        },
                    )
                }
                sessionDevices.forEach { dev ->
                    val selected = activeDevice?.id == dev.id
                    SurfaceTabPill(
                        label = dev.name,
                        selected = selected,
                        control = deviceControlState(dev),
                        kindIcon = if (dev.kind == MobileDevice.Kind.PHYSICAL) KettuIcon.Phone else KettuIcon.Devices,
                        onClick = { activeTab = ActiveSurfaceTab.Device(dev.id) },
                    )
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        when {
            loading -> {
                Box(modifier = Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    TurnDots(size = 20.dp, color = colors.fox, animated = true)
                }
            }
            activeTerminal != null -> {
                val term = activeTerminal
                val control = terminalControlState(term)
                val isStale = term.id in staleTerminalIds || term.exitCode != null
                SurfacesTerminalPane(
                    term = term,
                    control = control,
                    isStale = isStale,
                    terminalLocked = terminalLocked,
                    terminalLockFailure = terminalLockFailure,
                    agentName = agentName,
                    imeOpen = imeOpen,
                    showTapGuard = showTapGuard,
                    ctrlSticky = ctrlSticky,
                    shiftSticky = shiftSticky,
                    altSticky = altSticky,
                    terminalImeFocused = terminalImeFocused,
                    screenRevision = screenRevisions[term.id] ?: 0,
                    scrollOffset = scrollOffsets[term.id] ?: 0,
                    terminalFocusRequester = terminalFocusRequester,
                    terminalHardwareFocusRequester = terminalHardwareFocusRequester,
                    hardwareKeyController = hardwareKeyController,
                    coordinatorOf = ::coordinatorOf,
                    onScrollOffsetChange = { next -> scrollOffsets[term.id] = next },
                    onShowTapGuard = { showTapGuard = true },
                    onShowTerminalKeyboard = ::showTerminalKeyboard,
                    onHideTerminalKeyboard = ::hideTerminalKeyboard,
                    onTerminalImeFocusedChange = { terminalImeFocused = it },
                    onTerminalHardwareFocusedChange = { terminalHardwareFocused = it },
                    onToggleCtrl = { ctrlSticky = !ctrlSticky },
                    onToggleShift = { shiftSticky = !shiftSticky },
                    onToggleAlt = { altSticky = !altSticky },
                    onSendBytes = ::sendTerminalBytes,
                    onSendRawImmediate = ::sendTerminalRawImmediate,
                    onGridSizeChanged = { cols, rows ->
                        val next = TerminalGridSize(cols, rows)
                        if (viewportGridSize != next) {
                            viewportGridSize = next
                            val coord = coordinatorOf(term.id)
                            coord.resizeLocal(cols, rows)
                            resizeJob?.cancel()
                            resizeJob = scope.launch {
                                delay(TerminalStreamCoordinator.RESIZE_DEBOUNCE_MS)
                                if (term.id !in termTabsState.stale && !terminalSurface.portEnded && coord.needsRemoteResize(cols, rows)) {
                                    coord.markRemoteResizeSent(cols, rows)
                                    runCatching { host.terminals.resize(term.id, cols, rows) }
                                        .onFailure { err ->
                                            coord.invalidateRemoteResize(cols, rows)
                                            handleTerminalRpcFailure(err)
                                        }
                                }
                            }
                        }
                    },
                    onCopyVisibleText = { text ->
                        clipboard.setText(AnnotatedString(text))
                        app.showToast(KettuStrings.t("Copied"))
                    },
                    onRestart = {
                        scope.launch {
                            runCatching {
                                reopenTerminalsIfNeeded()
                                if (term.id in termTabsState.stale) {
                                    val g = viewportGridSize
                                    val created = host.terminals.create(
                                        projectPath = term.projectPath.ifEmpty { projectPath },
                                        cols = g?.cols ?: TerminalEmulator.DEFAULT_COLS,
                                        rows = g?.rows ?: TerminalEmulator.DEFAULT_ROWS,
                                        sessionId = term.sessionId ?: sessionRef.sessionId,
                                    )
                                    flushJobs.remove(term.id)?.cancel()
                                    terminalSurface.remove(term.id)
                                    screenRevisions.remove(term.id)
                                    scrollOffsets.remove(term.id)
                                    termTabsState.upsert(created)
                                    publishTerminals()
                                    activeTab = ActiveSurfaceTab.Terminal(created.id)
                                } else {
                                    val restarted = host.terminals.restart(term.id)
                                    termTabsState.upsert(restarted)
                                    publishTerminals()
                                    attachTerminal(restarted.id, forceReattach = true)
                                }
                            }.onFailure { err ->
                                handleTerminalRpcFailure(err)
                                app.showToast(err.message ?: KettuStrings.t("Restart failed"))
                            }
                        }
                    },
                    onUnlock = {
                        context.findHostActivity()?.let { act ->
                            app.lock.unlockTerminal(
                                activity = act,
                                title = KettuStrings.t("Unlock terminal"),
                                onFailure = { terminalLockFailure = it },
                            ) {
                                terminalLockFailure = null
                                terminalLocked = false
                            }
                        }
                    },
                    onOpenSecuritySettings = { openDeviceSecuritySettings(context) },
                    onStop = {
                        sendTerminalBytes("\u0003")
                        session.stopTurn()
                    },
                    onTakeOver = {
                        scope.launch {
                            runCatching { host.terminals.takeOver(term.id) }
                                .onFailure { err -> app.showToast(err.message ?: KettuStrings.t("Take over failed")) }
                        }
                    },
                    onHandBack = {
                        scope.launch {
                            runCatching { host.terminals.handBack(term.id) }
                                .onFailure { err -> app.showToast(err.message ?: KettuStrings.t("Hand back failed")) }
                        }
                    },
                )
            }
            activeDevice != null -> {
                val dev = activeDevice
                SurfacesDevicePane(
                    dev = dev,
                    control = deviceControlState(dev),
                    agentName = agentName,
                    deviceScreen = deviceScreen,
                    deviceBitmap = deviceBitmap,
                    hardwareReady = hardwareReady,
                    deviceStreamError = deviceStreamError,
                    deviceSurfaceSize = deviceSurfaceSize,
                    showTapGuard = showTapGuard,
                    showDeviceTypeBar = showDeviceTypeBar,
                    deviceTypeDraft = deviceTypeDraft,
                    deviceActionBusy = deviceActionBusy,
                    videoDecoder = videoDecoder,
                    onSurfaceSizeChanged = { deviceSurfaceSize = it },
                    onShowTapGuard = { showTapGuard = true },
                    onEnqueueInput = ::enqueueDeviceInput,
                    onDeviceTypeDraftChange = { deviceTypeDraft = it },
                    onStop = {
                        deviceActionBusy = true
                        scope.launch {
                            runCatching {
                                host.devices.stopAgent(dev.id, sessionRef.sessionId)
                                session.stopTurn()
                            }
                            deviceActionBusy = false
                        }
                    },
                    onTakeOver = {
                        deviceActionBusy = true
                        scope.launch {
                            runCatching {
                                host.devices.stopAgent(dev.id, sessionRef.sessionId)
                                localDeviceTakenOver = dev.id
                            }
                            deviceActionBusy = false
                        }
                    },
                    onHandBack = {
                        deviceActionBusy = true
                        scope.launch {
                            runCatching {
                                host.devices.handBack(dev.id, sessionRef.sessionId)
                                localDeviceTakenOver = null
                            }
                            deviceActionBusy = false
                        }
                    },
                )
            }
            else -> {
                SurfacesEmptyPane(
                    initialFocus = initialFocus,
                    hasDevices = allDevices.isNotEmpty(),
                    onNewTerminal = {
                        scope.launch {
                            runCatching {
                                reopenTerminalsIfNeeded()
                                val created = host.terminals.create(
                                    projectPath = projectPath,
                                    cols = TerminalEmulator.DEFAULT_COLS,
                                    rows = TerminalEmulator.DEFAULT_ROWS,
                                    sessionId = sessionRef.sessionId,
                                )
                                termTabsState.upsert(created)
                                publishTerminals()
                                activeTab = ActiveSurfaceTab.Terminal(created.id)
                            }.onFailure { err ->
                                handleTerminalRpcFailure(err)
                                app.showToast(err.message ?: KettuStrings.t("Couldn't open terminal"))
                            }
                        }
                    },
                    onOpenDeviceMenu = { addMenuOpen = true },
                )
            }
        }
    }

    // Hardware keys modal sheet for active device
    if (showHardwareKeysSheet && activeDevice != null) {
        val dev = activeDevice
        ModalBottomSheet(
            onDismissRequest = { showHardwareKeysSheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            DeviceHardwareKeysSheet(
                platform = dev.platform,
                onPress = { btn ->
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    enqueueDeviceInput(dev.id, MobileDeviceInput.Button(btn))
                },
            )
        }
    }

    // Rename terminal alert
    val renTerm = renamingTerminal
    if (renTerm != null) {
        AlertDialog(
            onDismissRequest = { renamingTerminal = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Rename terminal"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                OutlinedTextField(
                    value = renameDraft,
                    onValueChange = { renameDraft = it },
                    singleLine = true,
                    placeholder = { Text(renTerm.shell) },
                    modifier = Modifier.fillMaxWidth(),
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val nextName = renameDraft.trim()
                        renamingTerminal = null
                        scope.launch {
                            runCatching {
                                val updated = host.terminals.rename(renTerm.id, nextName)
                                termTabsState.upsert(updated)
                                publishTerminals()
                            }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Save"), color = colors.control)
                }
            },
            dismissButton = {
                TextButton(onClick = { renamingTerminal = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

@Composable
private fun SurfacesAddDropdownMenu(
    expanded: Boolean,
    hostName: String,
    allDevices: List<MobileDevice>,
    sessionId: String,
    onDismiss: () -> Unit,
    onNewTerminal: () -> Unit,
    onSelectDevice: (MobileDevice, Boolean) -> Unit,
) {
    val colors = Palette.colors
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        modifier = Modifier.background(colors.card),
    ) {
        DropdownMenuItem(
            text = { Text(KettuStrings.t("New terminal"), style = KettuType.body, color = colors.ink) },
            leadingIcon = { KettuIconView(icon = KettuIcon.Terminal, size = 16.dp, tint = colors.iconInk) },
            onClick = onNewTerminal,
        )
        if (allDevices.isNotEmpty()) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            Text(
                text = KettuStrings.tf("Devices on %@", hostName),
                style = KettuType.tag,
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 14.dp, vertical = 6.dp),
            )
            allDevices.forEach { dev ->
                val openedHere = dev.sessionId == sessionId
                DropdownMenuItem(
                    text = {
                        Column {
                            Text(dev.name, style = KettuType.body, color = colors.ink, maxLines = 1)
                            val meta = listOfNotNull(
                                dev.osVersion,
                                if (openedHere) KettuStrings.t("Open") else dev.state.name.lowercase(),
                            ).joinToString(" · ")
                            Text(meta, style = KettuType.tag, color = colors.ink3)
                        }
                    },
                    leadingIcon = {
                        KettuIconView(
                            icon = if (dev.kind == MobileDevice.Kind.PHYSICAL) KettuIcon.Phone else KettuIcon.Devices,
                            size = 16.dp,
                            tint = if (openedHere) colors.control else colors.iconInk,
                        )
                    },
                    onClick = { onSelectDevice(dev, openedHere) },
                )
            }
        }
    }
}

@Composable
private fun SurfacesMoreDropdownMenu(
    expanded: Boolean,
    activeTerminal: TerminalInfo?,
    activeDevice: MobileDevice?,
    agentName: String,
    deviceAppearance: String?,
    onDismiss: () -> Unit,
    onRenameTerminal: (TerminalInfo) -> Unit,
    onRevokeTerminalAgent: (TerminalInfo) -> Unit,
    onCloseTerminal: (TerminalInfo) -> Unit,
    onScreenshotDevice: (MobileDevice) -> Unit,
    onToggleDeviceTypeBar: () -> Unit,
    onOpenHardwareKeys: () -> Unit,
    onToggleDeviceAppearance: (MobileDevice, Boolean) -> Unit,
    onCloseDevice: (MobileDevice, Boolean) -> Unit,
) {
    val colors = Palette.colors
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        modifier = Modifier.background(colors.card),
    ) {
        if (activeTerminal != null) {
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Rename"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Rename, size = 16.dp, tint = colors.iconInk) },
                onClick = { onRenameTerminal(activeTerminal) },
            )
            if (activeTerminal.agentAllowed == true) {
                DropdownMenuItem(
                    text = { Text(KettuStrings.tf("Stop %@ using it", agentName), style = KettuType.body, color = colors.warning) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Stop, size = 16.dp, tint = colors.warning) },
                    onClick = { onRevokeTerminalAgent(activeTerminal) },
                )
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Close terminal"), style = KettuType.body, color = colors.dangerStrong) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Close, size = 16.dp, tint = colors.dangerStrong) },
                onClick = { onCloseTerminal(activeTerminal) },
            )
        } else if (activeDevice != null) {
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Screenshot"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Screenshot, size = 16.dp, tint = colors.iconInk) },
                onClick = { onScreenshotDevice(activeDevice) },
            )
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Type on the device"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Keyboard, size = 16.dp, tint = colors.iconInk) },
                onClick = onToggleDeviceTypeBar,
            )
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Hardware keys"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Command, size = 16.dp, tint = colors.iconInk) },
                onClick = onOpenHardwareKeys,
            )
            if (activeDevice.isVirtual) {
                val nextDark = deviceAppearance != "dark"
                DropdownMenuItem(
                    text = {
                        Text(
                            text = if (nextDark) KettuStrings.t("Dark appearance") else KettuStrings.t("Light appearance"),
                            style = KettuType.body,
                            color = colors.ink,
                        )
                    },
                    leadingIcon = {
                        KettuIconView(
                            icon = if (nextDark) KettuIcon.Moon else KettuIcon.Sun,
                            size = 16.dp,
                            tint = colors.iconInk,
                        )
                    },
                    onClick = { onToggleDeviceAppearance(activeDevice, nextDark) },
                )
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Disconnect"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Unlink, size = 16.dp, tint = colors.iconInk) },
                onClick = { onCloseDevice(activeDevice, false) },
            )
            if (activeDevice.isVirtual) {
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("Shut down"), style = KettuType.body, color = colors.dangerStrong) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Power, size = 16.dp, tint = colors.dangerStrong) },
                    onClick = { onCloseDevice(activeDevice, true) },
                )
            }
        }
    }
}

@Composable
private fun ColumnScope.SurfacesTerminalPane(
    term: TerminalInfo,
    control: SurfaceControlState,
    isStale: Boolean,
    terminalLocked: Boolean,
    terminalLockFailure: AppLockFailure?,
    agentName: String,
    imeOpen: Boolean,
    showTapGuard: Boolean,
    ctrlSticky: Boolean,
    shiftSticky: Boolean,
    altSticky: Boolean,
    terminalImeFocused: Boolean,
    screenRevision: Int,
    scrollOffset: Int,
    terminalFocusRequester: FocusRequester,
    terminalHardwareFocusRequester: FocusRequester,
    hardwareKeyController: TerminalHardwareKeyController,
    coordinatorOf: (String) -> TerminalStreamCoordinator,
    onScrollOffsetChange: (Int) -> Unit,
    onShowTapGuard: () -> Unit,
    onShowTerminalKeyboard: () -> Unit,
    onHideTerminalKeyboard: (Boolean) -> Unit,
    onTerminalImeFocusedChange: (Boolean) -> Unit,
    onTerminalHardwareFocusedChange: (Boolean) -> Unit,
    onToggleCtrl: () -> Unit,
    onToggleShift: () -> Unit,
    onToggleAlt: () -> Unit,
    onSendBytes: (String) -> Unit,
    onSendRawImmediate: (String) -> Unit,
    onGridSizeChanged: (Int, Int) -> Unit,
    onCopyVisibleText: (String) -> Unit,
    onRestart: () -> Unit,
    onUnlock: () -> Unit,
    onOpenSecuritySettings: () -> Unit,
    onStop: () -> Unit,
    onTakeOver: () -> Unit,
    onHandBack: () -> Unit,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    val heldByAgent = control == SurfaceControlState.AGENT
    val canType = !terminalLocked && !heldByAgent && !isStale
    val terminalImeController = remember(term.id) { TerminalImeInputController() }
    var imeClearEpoch by remember(term.id) { mutableIntStateOf(0) }

    // Optional "Started by <Agent>" strip or password Ask banner
    if (term.waiting == "password") {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.paneAsks.copy(alpha = 0.14f))
                .padding(horizontal = 14.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            TurnDots(size = 13.dp, color = colors.paneAsks)
            Text(
                text = KettuStrings.t("Waiting for a password in this terminal"),
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.paneAsksInk,
                modifier = Modifier.weight(1f),
            )
        }
    } else if (term.owner != null && control == SurfaceControlState.IDLE) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.subtle)
                .padding(horizontal = 14.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = KettuStrings.tf("Started by %@", agentName),
                style = KettuType.tag,
                color = colors.ink3,
                modifier = Modifier.weight(1f),
            )
            if (term.busy) {
                Text(
                    text = KettuStrings.t("Stop"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.dangerStrong,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable { onSendBytes("\u0003") }
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        }
    }

    // Terminal canvas viewport
    val effectiveTermBg = if (colors.hasCustomTerminalColors) colors.terminalBg else LiveTermBg
    val effectiveTermFg = if (colors.hasCustomTerminalColors) colors.terminalFg else LiveTermFg
    val effectiveTermCursor = if (colors.hasCustomTerminalColors) colors.terminalCursor else null
    val themeCodeTypeface = LocalActiveThemeFonts.current.codeTypeface
    val ansiRemap = remember(colors.hasCustomTerminalColors, colors.terminalAnsi) {
        if (!colors.hasCustomTerminalColors || colors.terminalAnsi.size < 16) {
            emptyMap()
        } else {
            val defaults = TerminalEmulator.ANSI_STD_COLORS.toList() + TerminalEmulator.ANSI_BRIGHT_COLORS.toList()
            buildMap(16) {
                defaults.forEachIndexed { idx, defaultArgb ->
                    val customArgb = colors.terminalAnsi[idx].toArgb()
                    if (customArgb != defaultArgb) put(defaultArgb, customArgb)
                }
            }
        }
    }
    Box(
        modifier = Modifier
            .weight(1f)
            .fillMaxWidth()
            .background(effectiveTermBg)
            .clickable(enabled = !terminalLocked) {
                if (heldByAgent) {
                    onShowTapGuard()
                } else if (!isStale) {
                    onShowTerminalKeyboard()
                }
            },
    ) {
        val snapshot = remember(term.id, screenRevision, scrollOffset) {
            coordinatorOf(term.id).emulator.snapshot(scrollOffset)
        }
        TerminalCanvasView(
            snapshot = snapshot,
            fontSizeSp = 12,
            defaultBg = effectiveTermBg,
            defaultFg = effectiveTermFg,
            caretBg = effectiveTermCursor,
            ansiRemap = ansiRemap,
            customTypeface = themeCodeTypeface,
            scrollOffset = scrollOffset,
            onScrollOffsetChange = onScrollOffsetChange,
            onTap = {
                if (!terminalLocked) {
                    if (heldByAgent) {
                        onShowTapGuard()
                    } else if (!isStale) {
                        onShowTerminalKeyboard()
                    }
                }
            },
            onGridSizeChanged = onGridSizeChanged,
            onCopyVisibleText = onCopyVisibleText,
            modifier = Modifier
                .fillMaxSize()
                .onPreviewKeyEvent { keyEvent ->
                    if (!canType || terminalImeFocused) {
                        return@onPreviewKeyEvent false
                    }
                    val result = hardwareKeyController.onKeyEvent(
                        native = keyEvent.nativeKeyEvent,
                        encodeArrowKey = { dir -> coordinatorOf(term.id).encodeArrowKey(dir) },
                    )
                    if (result.consumed) {
                        result.bytesToSend?.let { bytes ->
                            terminalImeController.onExternalKeySent()
                            if (result.rawImmediate) {
                                onSendRawImmediate(bytes)
                            } else {
                                onSendBytes(bytes)
                            }
                        }
                        true
                    } else {
                        false
                    }
                }
                .focusRequester(terminalHardwareFocusRequester)
                .onFocusChanged {
                    onTerminalHardwareFocusedChange(it.isFocused)
                    if (!it.isFocused) hardwareKeyController.reset()
                }
                .focusable(enabled = canType)
                .then(if (terminalLocked) Modifier.blur(12.dp) else Modifier),
        )

        // Invisible direct keyboard receiver (replaces legacy bottom command bar!)
        if (canType) {
            TerminalHiddenImeField(
                controller = terminalImeController,
                focusRequester = terminalFocusRequester,
                hasStickyModifier = ctrlSticky || shiftSticky || altSticky,
                clearEpoch = imeClearEpoch,
                onSendBytes = onSendBytes,
                onFocusChanged = onTerminalImeFocusedChange,
            )
        }

        // Exited / disconnected banner with Restart
        if (isStale && !terminalLocked) {
            Row(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .padding(12.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(LiveTermSurface)
                    .border(0.5.dp, LiveTermLine, RoundedCornerShape(12.dp))
                    .padding(horizontal = 14.dp, vertical = 9.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = term.exitCode?.let { KettuStrings.tf("Process exited (%lld)", it) }
                        ?: KettuStrings.t("Terminal disconnected"),
                    style = KettuType.facts,
                    color = LiveTermMuted,
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.t("Restart"),
                    icon = KettuIcon.Refresh,
                    compact = true,
                    onClick = onRestart,
                )
            }
        }

        SurfaceTapGuardBubble(
            visible = showTapGuard,
            message = KettuStrings.t("Take over to type in this terminal yourself"),
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = 12.dp),
        )

        // Biometric 5-min security lock overlay
        if (terminalLocked) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.62f))
                    .padding(24.dp),
                contentAlignment = Alignment.Center,
            ) {
                KettuCard(modifier = Modifier.fillMaxWidth()) {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(48.dp)
                                .clip(CircleShape)
                                .background(colors.controlTint),
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Lock, size = 24.dp, tint = colors.control)
                        }
                        Text(text = KettuStrings.t("Terminal is locked"), style = KettuType.navTitle, color = colors.ink)
                        Text(
                            text = KettuStrings.t("Verify your identity to view and type in your computer's terminal."),
                            style = KettuType.facts,
                            color = colors.ink3,
                            textAlign = TextAlign.Center,
                        )
                        terminalLockFailure?.let { failure ->
                            Text(
                                text = failure.message,
                                style = KettuType.facts,
                                color = colors.dangerStrong,
                                textAlign = TextAlign.Center,
                            )
                            if (failure.needsDeviceSetup) {
                                KettuButton(
                                    text = KettuStrings.t("Open security settings"),
                                    icon = KettuIcon.External,
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = onOpenSecuritySettings,
                                )
                            }
                        }
                        KettuButton(
                            text = KettuStrings.t("Unlock terminal"),
                            icon = KettuIcon.Fingerprint,
                            onClick = onUnlock,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }
        }
    }

    // Single compact dark auxiliary keybar:
    // [⌨] | esc · tab · ^C · ctrl · shift · alt · ← · ↓ · ↑ · → · ↵
    if (canType) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(LiveTermSurface)
                .border(0.5.dp, LiveTermLine)
                .padding(horizontal = 8.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            CompactTermIconKey(
                icon = KettuIcon.Keyboard,
                contentDescription = if (imeOpen) KettuStrings.t("Hide keyboard") else KettuStrings.t("Show keyboard"),
                active = imeOpen,
                onClick = {
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    if (imeOpen) {
                        onHideTerminalKeyboard(canType)
                    } else {
                        onShowTerminalKeyboard()
                    }
                },
            )
            Box(
                modifier = Modifier
                    .padding(horizontal = 6.dp)
                    .width(1.dp)
                    .height(18.dp)
                    .background(LiveTermLine),
            )
            Row(
                modifier = Modifier
                    .weight(1f)
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                val arrow: (Char) -> String = { dir -> coordinatorOf(term.id).encodeArrowKey(dir) }
                CompactTermKey("esc") {
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    terminalImeController.onExternalKeySent()
                    onSendBytes("\u001B")
                }
                CompactTermKey("tab") {
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    terminalImeController.onExternalKeySent()
                    onSendBytes("\t")
                }
                CompactTermKey("^C") {
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    terminalImeController.reset()
                    imeClearEpoch++
                    onSendRawImmediate(TERMINAL_CTRL_C)
                }
                CompactTermKey("ctrl", active = ctrlSticky, onClick = onToggleCtrl)
                CompactTermKey("shift", active = shiftSticky, onClick = onToggleShift)
                CompactTermKey("alt", active = altSticky, onClick = onToggleAlt)
                CompactTermKey("←") { terminalImeController.onExternalKeySent(); onSendBytes(arrow('D')) }
                CompactTermKey("↓") { terminalImeController.onExternalKeySent(); onSendBytes(arrow('B')) }
                CompactTermKey("↑") { terminalImeController.onExternalKeySent(); onSendBytes(arrow('A')) }
                CompactTermKey("→") { terminalImeController.onExternalKeySent(); onSendBytes(arrow('C')) }
                CompactTermKey("↵") { terminalImeController.onExternalKeySent(); onSendBytes(TERMINAL_ENTER) }
            }
        }
    }

    // Bottom operator card when agent controls or user took over
    if (!terminalLocked) {
        SurfaceOperatorCard(
            control = control,
            title = when (control) {
                SurfaceControlState.AGENT -> KettuStrings.tf("%@ is using this terminal", agentName)
                SurfaceControlState.ASKS -> KettuStrings.tf("%@ needs input in this terminal", agentName)
                SurfaceControlState.YOU -> KettuStrings.t("You're using this terminal")
                SurfaceControlState.IDLE -> ""
            },
            subtitle = when (control) {
                SurfaceControlState.AGENT -> KettuStrings.t("Take over to type in it yourself")
                SurfaceControlState.ASKS -> KettuStrings.t("Type what it asked for in the terminal")
                SurfaceControlState.YOU -> KettuStrings.t("Tap Hand back when you're done")
                SurfaceControlState.IDLE -> ""
            },
            onStop = onStop,
            onTakeOver = onTakeOver,
            onHandBack = onHandBack,
        )
    }
}

@Composable
private fun ColumnScope.SurfacesDevicePane(
    dev: MobileDevice,
    control: SurfaceControlState,
    agentName: String,
    deviceScreen: MobileDeviceScreen?,
    deviceBitmap: ImageBitmap?,
    hardwareReady: Boolean,
    deviceStreamError: String?,
    deviceSurfaceSize: IntSize,
    showTapGuard: Boolean,
    showDeviceTypeBar: Boolean,
    deviceTypeDraft: String,
    deviceActionBusy: Boolean,
    videoDecoder: DeviceVideoDecoder,
    onSurfaceSizeChanged: (IntSize) -> Unit,
    onShowTapGuard: () -> Unit,
    onEnqueueInput: (String, MobileDeviceInput) -> Unit,
    onDeviceTypeDraftChange: (String) -> Unit,
    onStop: () -> Unit,
    onTakeOver: () -> Unit,
    onHandBack: () -> Unit,
) {
    val colors = Palette.colors
    val agentControls = control == SurfaceControlState.AGENT
    val aspect = remember(deviceScreen, deviceBitmap) {
        resolveDeviceSurfaceAspect(
            screenWidth = deviceScreen?.width ?: 0,
            screenHeight = deviceScreen?.height ?: 0,
            fallbackWidth = deviceBitmap?.width ?: 0,
            fallbackHeight = deviceBitmap?.height ?: 0,
        )
    }

    // Optional setup checklist for physical devices with unresolved problems
    if (dev.problems.isNotEmpty()) {
        DeviceSetupChecklistCard(
            device = dev,
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
        )
    }

    // Live Device screen stage on diagonal tray + outer control halo
    SurfaceDiagonalTray(
        modifier = Modifier
            .weight(1f)
            .fillMaxWidth(),
    ) {
        BoxWithConstraints(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 16.dp, vertical = 14.dp),
            contentAlignment = Alignment.Center,
        ) {
            val containerW = if (constraints.hasBoundedWidth) constraints.maxWidth.toFloat() else maxWidth.value
            val containerH = if (constraints.hasBoundedHeight) constraints.maxHeight.toFloat() else maxHeight.value
            val fit = computeDeviceSurfaceFit(
                containerWidth = containerW,
                containerHeight = containerH,
                streamAspect = aspect,
            )
            val fitModifier = if (fit.matchHeightConstraintsFirst) {
                Modifier
                    .fillMaxHeight()
                    .aspectRatio(fit.aspect, matchHeightConstraintsFirst = true)
            } else {
                Modifier
                    .fillMaxWidth()
                    .aspectRatio(fit.aspect, matchHeightConstraintsFirst = false)
            }
            SurfaceOuterHalo(
                control = control,
                cornerRadius = 22.dp,
                modifier = fitModifier
                    .onSizeChanged(onSurfaceSizeChanged)
                    .pointerInput(dev.id, agentControls) {
                        awaitEachGesture {
                            val down = awaitFirstDown()
                            if (agentControls) {
                                onShowTapGuard()
                                return@awaitEachGesture
                            }
                            val startSize = if (size.width > 0 && size.height > 0) size else deviceSurfaceSize
                            val beginTouch = mapDeviceSurfaceTouch(
                                positionX = down.position.x,
                                positionY = down.position.y,
                                surfaceWidth = startSize.width,
                                surfaceHeight = startSize.height,
                            ) ?: return@awaitEachGesture
                            onEnqueueInput(
                                dev.id,
                                MobileDeviceInput.Touch(
                                    MobileDeviceInput.TouchPhase.BEGIN,
                                    beginTouch.x,
                                    beginTouch.y,
                                    finger = 0,
                                ),
                            )
                            var lastTouch = beginTouch
                            while (true) {
                                val event = awaitPointerEvent()
                                val change = event.changes.firstOrNull() ?: break
                                val activeSize = if (size.width > 0 && size.height > 0) size else deviceSurfaceSize
                                val currentTouch = mapDeviceSurfaceTouch(
                                    positionX = change.position.x,
                                    positionY = change.position.y,
                                    surfaceWidth = activeSize.width,
                                    surfaceHeight = activeSize.height,
                                )
                                if (currentTouch != null) {
                                    lastTouch = currentTouch
                                }
                                if (change.pressed) {
                                    if (currentTouch != null) {
                                        onEnqueueInput(
                                            dev.id,
                                            MobileDeviceInput.Touch(
                                                MobileDeviceInput.TouchPhase.MOVE,
                                                currentTouch.x,
                                                currentTouch.y,
                                                finger = 0,
                                            ),
                                        )
                                    }
                                } else {
                                    onEnqueueInput(
                                        dev.id,
                                        MobileDeviceInput.Touch(
                                            MobileDeviceInput.TouchPhase.END,
                                            lastTouch.x,
                                            lastTouch.y,
                                            finger = 0,
                                        ),
                                    )
                                    break
                                }
                            }
                        }
                    },
            ) {
                Box(modifier = Modifier.fillMaxSize().background(Color.Black)) {
                    // Hardware-decoded MediaCodec TextureView
                    AndroidView(
                        factory = { ctx ->
                            TextureView(ctx).apply {
                                surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                                    private var attachedSurface: Surface? = null
                                    override fun onSurfaceTextureAvailable(st: SurfaceTexture, width: Int, height: Int) {
                                        val s = Surface(st)
                                        attachedSurface = s
                                        videoDecoder.attachSurface(s, width, height)
                                    }
                                    override fun onSurfaceTextureSizeChanged(st: SurfaceTexture, width: Int, height: Int) {
                                        videoDecoder.updateScreenHint(width, height)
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
                    // Fallback PNG screenshot bitmap while hardware stream initializes
                    if (!hardwareReady && deviceBitmap != null) {
                        Image(
                            bitmap = deviceBitmap,
                            contentDescription = dev.name,
                            contentScale = ContentScale.FillBounds,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    if (!hardwareReady && deviceBitmap == null) {
                        Column(
                            modifier = Modifier.align(Alignment.Center).padding(16.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            if (deviceStreamError != null) {
                                KettuIconView(icon = KettuIcon.Alert, size = 24.dp, tint = colors.dangerStrong)
                                Text(
                                    text = deviceStreamError,
                                    style = KettuType.tag,
                                    color = Color.White,
                                    textAlign = TextAlign.Center,
                                )
                            } else {
                                TurnDots(size = 18.dp, color = colors.paneAgent, animated = true)
                                Text(
                                    text = KettuStrings.t("Connecting to screen…"),
                                    style = KettuType.tag,
                                    color = Color.White.copy(alpha = 0.8f),
                                )
                            }
                        }
                    }
                }
            }

            SurfaceTapGuardBubble(
                visible = showTapGuard,
                message = KettuStrings.t("Take over to tap and swipe here yourself"),
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 10.dp),
            )
        }
    }

    // Inline IME typing bar when "Type on the device" is enabled
    if (showDeviceTypeBar) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.card)
                .border(0.5.dp, colors.line)
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
            ) {
                if (deviceTypeDraft.isEmpty()) {
                    Text(KettuStrings.t("Type on the device…"), style = KettuType.body, color = colors.faint)
                }
                BasicTextField(
                    value = deviceTypeDraft,
                    onValueChange = onDeviceTypeDraftChange,
                    singleLine = true,
                    textStyle = KettuType.body.copy(color = colors.ink),
                    cursorBrush = SolidColor(colors.control),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(
                        onSend = {
                            val txt = deviceTypeDraft
                            if (txt.isNotEmpty()) {
                                onEnqueueInput(dev.id, MobileDeviceInput.Text(txt))
                                onDeviceTypeDraftChange("")
                            }
                        },
                    ),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            KettuButton(
                text = KettuStrings.t("Send"),
                compact = true,
                enabled = deviceTypeDraft.isNotEmpty(),
                onClick = {
                    val txt = deviceTypeDraft
                    onEnqueueInput(dev.id, MobileDeviceInput.Text(txt))
                    onDeviceTypeDraftChange("")
                },
            )
        }
    }

    // Bottom operator card with separated Stop + Take over / Hand back
    SurfaceOperatorCard(
        control = control,
        title = if (control == SurfaceControlState.YOU) {
            KettuStrings.tf("You're using %@", dev.name)
        } else {
            KettuStrings.tf("%@ is using %@", dev.operatedBy?.agentName ?: agentName, dev.name)
        },
        subtitle = if (control == SurfaceControlState.YOU) {
            KettuStrings.t("Tap Hand back when you're done")
        } else {
            KettuStrings.t("Take over to tap and swipe on it yourself")
        },
        busy = deviceActionBusy,
        onStop = onStop,
        onTakeOver = onTakeOver,
        onHandBack = onHandBack,
    )
}

@Composable
private fun ColumnScope.SurfacesEmptyPane(
    initialFocus: SurfaceInitialFocus,
    hasDevices: Boolean,
    onNewTerminal: () -> Unit,
    onOpenDeviceMenu: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .weight(1f)
            .fillMaxWidth()
            .padding(28.dp),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(56.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.card)
                    .border(0.5.dp, colors.line, RoundedCornerShape(16.dp)),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = if (initialFocus == SurfaceInitialFocus.Device) KettuIcon.Devices else KettuIcon.Terminal,
                    size = 26.dp,
                    tint = colors.ink2,
                )
            }
            Text(
                text = if (initialFocus == SurfaceInitialFocus.Device) {
                    KettuStrings.t("No device open")
                } else {
                    KettuStrings.t("No terminal open")
                },
                style = KettuType.navTitle,
                color = colors.ink,
            )
            Text(
                text = if (initialFocus == SurfaceInitialFocus.Device) {
                    KettuStrings.t("Open a terminal or pick a simulator, emulator, or phone from +.")
                } else {
                    KettuStrings.t(
                        "A command you run or put in the terminal from a reply opens here. " +
                            "You can also open a terminal yourself.",
                    )
                },
                style = KettuType.facts,
                color = colors.ink3,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(4.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                KettuButton(
                    text = KettuStrings.t("New terminal"),
                    icon = KettuIcon.Terminal,
                    style = KettuButtonStyle.Primary,
                    onClick = onNewTerminal,
                )
                if (hasDevices) {
                    KettuButton(
                        text = KettuStrings.t("Open a device"),
                        icon = KettuIcon.Devices,
                        style = KettuButtonStyle.Subtle,
                        onClick = onOpenDeviceMenu,
                    )
                }
            }
        }
    }
}

@Composable
private fun CompactTermIconKey(
    icon: KettuIcon,
    contentDescription: String,
    active: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(7.dp))
            .background(if (active) colors.control else Color(0xFF252A36))
            .border(0.5.dp, if (active) colors.control else LiveTermLine, RoundedCornerShape(7.dp))
            .clickable(onClick = onClick)
            .semantics { this.contentDescription = contentDescription }
            .padding(horizontal = 9.dp, vertical = 6.dp),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(
            icon = icon,
            size = 15.dp,
            tint = if (active) Color.White else LiveTermFg,
        )
    }
}

@Composable
private fun CompactTermKey(
    label: String,
    active: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(7.dp))
            .background(if (active) colors.control else Color(0xFF252A36))
            .border(0.5.dp, if (active) colors.control else LiveTermLine, RoundedCornerShape(7.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            fontFamily = KettuMonoFont,
            fontSize = 12.sp,
            fontWeight = FontWeight.Medium,
            color = if (active) Color.White else LiveTermFg,
        )
    }
}

@Composable
private fun DeviceHardwareKeysSheet(
    platform: MobileDevice.Platform,
    onPress: (MobileDeviceButton) -> Unit,
) {
    val colors = Palette.colors
    val buttons = remember(platform) { MobileDeviceButton.of(platform) }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(text = KettuStrings.t("Hardware keys"), style = KettuType.navTitle, color = colors.ink)
        buttons.chunked(3).forEach { row ->
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                row.forEach { btn ->
                    val (icon, label) = hardwareKeyMeta(btn)
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.subtle)
                            .clickable { onPress(btn) }
                            .padding(vertical = 14.dp, horizontal = 8.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        KettuIconView(icon = icon, size = 20.dp, tint = colors.ink)
                        Text(
                            text = label,
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
        Spacer(Modifier.height(10.dp))
    }
}

private fun hardwareKeyMeta(button: MobileDeviceButton): Pair<KettuIcon, String> = when (button) {
    MobileDeviceButton.HOME -> KettuIcon.Home to KettuStrings.t("Home")
    MobileDeviceButton.BACK -> KettuIcon.Back to KettuStrings.t("Back")
    MobileDeviceButton.RECENTS -> KettuIcon.Layers to KettuStrings.t("Recent apps")
    MobileDeviceButton.LOCK -> KettuIcon.Lock to KettuStrings.t("Lock")
    MobileDeviceButton.ROTATE -> KettuIcon.ScreenRotate to KettuStrings.t("Rotate")
    MobileDeviceButton.VOLUME_UP -> KettuIcon.VolumeUp to KettuStrings.t("Volume up")
    MobileDeviceButton.VOLUME_DOWN -> KettuIcon.VolumeDown to KettuStrings.t("Volume down")
}

@Composable
private fun DeviceSetupChecklistCard(
    device: MobileDevice,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    KettuCard(modifier = modifier.fillMaxWidth(), padding = PaddingValues(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            KettuIconView(icon = KettuIcon.AlertCircle, size = 18.dp, tint = colors.warning)
            Text(
                text = KettuStrings.tf("%@ needs setup", device.name),
                style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
            )
        }
        Spacer(Modifier.height(6.dp))
        device.problems.forEach { problem ->
            Row(
                modifier = Modifier.padding(vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Box(modifier = Modifier.size(5.dp).clip(CircleShape).background(colors.warning))
                Text(
                    text = deviceProblemDescription(problem),
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            }
        }
    }
}

private fun deviceProblemDescription(problem: MobileDeviceProblem): String = when (problem) {
    MobileDeviceProblem.XCODE_MISSING -> KettuStrings.t("Install Xcode on the host computer")
    MobileDeviceProblem.APPLE_SILICON_REQUIRED -> KettuStrings.t("Apple Silicon is required for this simulator")
    MobileDeviceProblem.ANDROID_SDK_MISSING -> KettuStrings.t("Install the Android SDK on the host computer")
    MobileDeviceProblem.DEVELOPER_MODE_OFF -> KettuStrings.t("Turn on Developer Mode on the phone")
    MobileDeviceProblem.NOT_PAIRED -> KettuStrings.t("Trust this computer on the phone")
    MobileDeviceProblem.DDI_NOT_MOUNTED -> KettuStrings.t("Mount the Developer Disk Image via Xcode")
    MobileDeviceProblem.USB_REQUIRED -> KettuStrings.t("Connect the phone with a USB cable")
    MobileDeviceProblem.IOS_27_FOR_INPUT -> KettuStrings.t("Update iOS to enable touch input")
    MobileDeviceProblem.RUNNER_UNSIGNED -> KettuStrings.t("Sign the device test runner in Xcode")
    MobileDeviceProblem.RUNNER_UNTRUSTED -> KettuStrings.t("Trust the developer certificate in Settings")
    MobileDeviceProblem.UI_AUTOMATION_OFF -> KettuStrings.t("Enable UI Automation in Developer Settings")
    MobileDeviceProblem.USB_DEBUGGING_UNAUTHORIZED -> KettuStrings.t("Allow USB debugging on the Android phone")
    MobileDeviceProblem.OFFLINE -> KettuStrings.t("Reconnect the device to the computer")
}

private fun Context.findHostActivity(): FragmentActivity? {
    var cur: Context? = this
    while (cur is ContextWrapper) {
        if (cur is FragmentActivity) return cur
        cur = cur.baseContext
    }
    return cur as? FragmentActivity
}
