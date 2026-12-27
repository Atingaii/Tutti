package cn.sparkon.tutti.ui.remotedesktop

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.os.SystemClock
import android.view.SurfaceHolder
import android.view.SurfaceView
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AllowLandscapeEffect
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.common.topSafeInsetPadding
import sh.kettu.kit.model.RemoteDesktopCodec
import sh.kettu.kit.model.RemoteDesktopInputEvent
import sh.kettu.kit.model.RemoteDesktopKeyAction
import sh.kettu.kit.model.RemoteDesktopMode
import sh.kettu.kit.model.RemoteDesktopModifier
import sh.kettu.kit.model.RemoteDesktopRouteKind
import sh.kettu.kit.model.StickyModifierState
import sh.kettu.kit.model.TrackpadViewportState
import sh.kettu.kit.remote.P2pFailureReason
import java.util.Locale
import kotlin.math.roundToInt

private val HudGlassBg = Color(0xD614161B)
private val HudGlassBorder = Color(0x2BFFFFFF)
private val HudInk = Color(0xFFF5F7FA)
private val HudInkMuted = Color(0xB8E2E7F0)
private val SkyBannerBg = Color(0xEB0B263B)
private val SkyBannerBorder = Color(0x8038BDF8)
private val SkyBannerAccent = Color(0xFF38BDF8)
private val AmberBannerBg = Color(0xEB2F210B)
private val AmberBannerBorder = Color(0x80F59E0B)
private val AmberBannerAccent = Color(0xFFFBBF24)
private val BadgePillBg = Color(0x26FFFFFF)

/** How long the computer may still say where the pointer was before the finger went up. */
private const val CURSOR_ECHO_MS = 400L

/**
 * Full-screen native Remote Desktop viewer backed by binary Data Lane (`rd/control` + `rd/video`),
 * WebRTC ICE/DataChannel P2P NAT traversal, strict official-relay hard-ban restriction UX,
 * hardware `MediaCodec` H.264 decoding with JPEG fallback, local cursor overlay, and compact
 * real-time stream Diagnostics HUD.
 */
@Composable
fun RemoteDesktopScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val colors = Palette.colors
    val hostUi by host.state.collectAsState()
    val scope = rememberCoroutineScope()
    val haptics = rememberKettuHaptics()
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val configuration = LocalConfiguration.current

    val isTablet = configuration.smallestScreenWidthDp >= 600
    val isMacHost = remember(hostUi.platform, hostUi.hostDetails?.system) {
        val sys = (hostUi.hostDetails?.system ?: hostUi.platform).orEmpty().lowercase()
        sys.contains("mac") || sys.contains("darwin")
    }

    // Unlock landscape orientation on phones during active viewing and hide system bars immersively.
    AllowLandscapeEffect()
    ImmersiveSystemBarsEffect(context)

    var touchMode by remember(host.id) {
        mutableStateOf(if (isTablet) RemoteDesktopTouchMode.DIRECT else RemoteDesktopTouchMode.TRACKPAD)
    }
    var localTouchLocked by remember(host.id) { mutableStateOf(false) }
    var toolbarExpanded by remember(host.id) { mutableStateOf(true) }
    var showDisplayMenu by remember { mutableStateOf(false) }
    var showDiagnosticsHud by remember(host.id) { mutableStateOf(false) }

    var viewport by remember(host.id) { mutableStateOf(TrackpadViewportState()) }
    var isLocalDragging by remember(host.id) { mutableStateOf(false) }
    var lastTouchEndMs by remember(host.id) { mutableLongStateOf(0L) }
    var stickyModifiers by remember(host.id) { mutableStateOf(StickyModifierState()) }

    val latestTouchMode = rememberUpdatedState(touchMode)

    val controller = remember(host.id) {
        RemoteDesktopSessionController(
            host = host,
            scope = scope,
            onRemoteCursorUpdate = { cursor ->
                // What the computer says while a finger moves the pointer, and just after, is where it was.
                val echo = SystemClock.uptimeMillis() - lastTouchEndMs < CURSOR_ECHO_MS
                if (!isLocalDragging && !echo) {
                    viewport = viewport.withRemoteCursor(
                        x = cursor.x.toFloat(),
                        y = cursor.y.toFloat(),
                        edgeFollow = latestTouchMode.value == RemoteDesktopTouchMode.TRACKPAD,
                    )
                }
            },
            onToast = { message -> app.showToast(message) },
            phoneClipboard = AndroidPhoneClipboard(context.applicationContext),
        )
    }
    val session by controller.uiState.collectAsState()

    val canControl = session.viewerId != null &&
        session.phase is RemoteDesktopSessionUiState.Phase.Live &&
        session.mode == RemoteDesktopMode.CONTROL &&
        !localTouchLocked

    val latestCanControl = rememberUpdatedState(canControl)
    val latestStickyModifiers = rememberUpdatedState(stickyModifiers)

    LaunchedEffect(controller) {
        controller.start()
    }

    DisposableEffect(controller) {
        onDispose {
            controller.closeAndRelease()
        }
    }

    DisposableEffect(lifecycleOwner, controller) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_STOP -> controller.setLifecyclePaused(true)
                Lifecycle.Event.ON_START -> controller.setLifecyclePaused(false)
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    fun closeSessionAndExit() {
        controller.closeAndRelease()
        onBack()
    }

    BackHandler { closeSessionAndExit() }

    fun handleSendKey(code: String, extraModifiers: List<RemoteDesktopModifier>) {
        val combined = LinkedHashSet<RemoteDesktopModifier>().apply {
            addAll(stickyModifiers.activeModifiers())
            addAll(extraModifiers)
        }.toList()
        controller.sendInput(
            RemoteDesktopInputEvent.Key(
                code = code,
                action = RemoteDesktopKeyAction.PRESS,
                modifiers = combined,
            ),
        )
        stickyModifiers = stickyModifiers.consumeOneShot()
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black),
    ) {
        // 1. Full-screen video surface + gesture layer + local cursor overlay.
        BoxWithConstraints(
            modifier = Modifier
                .fillMaxSize()
                .clipToBounds(),
        ) {
            val density = LocalDensity.current
            val containerW = with(density) { maxWidth.toPx() }
            val containerH = with(density) { maxHeight.toPx() }
            val videoRect = remember(containerW, containerH, session.videoWidth, session.videoHeight) {
                computeLetterboxRect(containerW, containerH, session.videoWidth, session.videoHeight)
            }
            val latestVideoRect = rememberUpdatedState(videoRect)

            val translateX = (0.5f - viewport.panX) * videoRect.width * viewport.zoom
            val translateY = (0.5f - viewport.panY) * videoRect.height * viewport.zoom

            val surfaceWidthDp = with(density) { videoRect.width.toDp() }
            val surfaceHeightDp = with(density) { videoRect.height.toDp() }

            Box(
                modifier = Modifier
                    .align(Alignment.Center)
                    .size(surfaceWidthDp, surfaceHeightDp)
                    .clipToBounds(),
            ) {
                if (session.activeCodec == RemoteDesktopCodec.H264 && session.fallbackBitmap == null) {
                    AndroidView(
                        modifier = Modifier.fillMaxSize(),
                        factory = { ctx ->
                            SurfaceView(ctx).apply {
                                holder.addCallback(
                                    object : SurfaceHolder.Callback {
                                        override fun surfaceCreated(holder: SurfaceHolder) {
                                            controller.attachSurface(holder.surface, width, height)
                                        }

                                        override fun surfaceChanged(
                                            holder: SurfaceHolder,
                                            format: Int,
                                            width: Int,
                                            height: Int,
                                        ) {
                                            controller.attachSurface(holder.surface, width, height)
                                        }

                                        override fun surfaceDestroyed(holder: SurfaceHolder) {
                                            controller.detachSurfaceBlocking()
                                        }
                                    },
                                )
                            }
                        },
                        update = { view ->
                            view.scaleX = viewport.zoom
                            view.scaleY = viewport.zoom
                            view.translationX = translateX
                            view.translationY = translateY
                        },
                    )
                }

                // Software JPEG fallback layer (when codec == jpeg or hardware decoder fell back).
                val bmp = session.fallbackBitmap
                if (bmp != null) {
                    Image(
                        bitmap = bmp.asImageBitmap(),
                        contentDescription = hostUi.name,
                        contentScale = ContentScale.FillBounds,
                        modifier = Modifier
                            .fillMaxSize()
                            .graphicsLayer {
                                scaleX = viewport.zoom
                                scaleY = viewport.zoom
                                translationX = translateX
                                translationY = translateY
                            },
                    )
                }
            }

            // Full-canvas touch gesture capture surface.
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .pointerInput(host.id) {
                        detectRemoteDesktopGestures(
                            coroutineScope = scope,
                            getTouchMode = { latestTouchMode.value },
                            getCanControl = { latestCanControl.value },
                            getViewport = { viewport },
                            setViewport = { viewport = it },
                            getVideoRect = { latestVideoRect.value },
                            getActiveModifiers = { latestStickyModifiers.value.activeModifiers() },
                            onConsumeOneShotModifiers = {
                                stickyModifiers = stickyModifiers.consumeOneShot()
                            },
                            onSendInput = { controller.sendInput(it) },
                            onSetLocalDragging = { dragging ->
                                if (isLocalDragging && !dragging) lastTouchEndMs = SystemClock.uptimeMillis()
                                isLocalDragging = dragging
                            },
                            onHapticTick = { haptics.segmentTick() },
                            onReadOnlyTouchAttempt = {
                                if (localTouchLocked) {
                                    app.showToast(KettuStrings.t("Touch input is locked (read-only)"))
                                }
                            },
                        )
                    },
            )

            // Crisp local cursor overlay whenever in Trackpad mode OR host stripped cursor (`cursorIncluded == false`).
            if (session.shouldRenderLocalCursor(touchMode)) {
                RemoteDesktopCursorOverlay(
                    viewport = viewport,
                    videoRect = videoRect,
                    shape = session.cursorShape,
                    visible = session.cursorVisible,
                )
            }
        }

        // 2. Top compact HUD pills + expandable Diagnostics HUD + banners.
        Column(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .fillMaxWidth()
                .topSafeInsetPadding()
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                // Back button pill.
                Box(
                    modifier = Modifier
                        .size(36.dp)
                        .clip(CircleShape)
                        .background(HudGlassBg)
                        .border(0.75.dp, HudGlassBorder, CircleShape)
                        .clickable(onClick = ::closeSessionAndExit),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(
                        icon = KettuIcon.Back,
                        size = 16.dp,
                        tint = HudInk,
                        contentDescription = KettuStrings.t("Back"),
                    )
                }

                // Tappable host status + transport badge + live RTT/FPS pill (toggles Diagnostics HUD).
                val shortBadge = shortRouteBadge(session.routeKind)
                val metricsSummary = formatMetricsSummary(session)
                val statusDotColor = when (session.phase) {
                    is RemoteDesktopSessionUiState.Phase.Live -> colors.online
                    is RemoteDesktopSessionUiState.Phase.Connecting,
                    is RemoteDesktopSessionUiState.Phase.ConnectingP2p,
                    is RemoteDesktopSessionUiState.Phase.ReconnectingP2p,
                    is RemoteDesktopSessionUiState.Phase.Paused,
                    is RemoteDesktopSessionUiState.Phase.Restricted,
                    -> colors.warning
                    is RemoteDesktopSessionUiState.Phase.Closed,
                    is RemoteDesktopSessionUiState.Phase.Failed,
                    -> colors.dangerStrong
                }

                Row(
                    modifier = Modifier
                        .weight(1f, fill = false)
                        .clip(CircleShape)
                        .background(HudGlassBg)
                        .border(
                            0.75.dp,
                            if (showDiagnosticsHud) SkyBannerBorder else HudGlassBorder,
                            CircleShape,
                        )
                        .clickable {
                            haptics.segmentTick()
                            showDiagnosticsHud = !showDiagnosticsHud
                        }
                        .padding(horizontal = 11.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(7.dp)
                            .clip(CircleShape)
                            .background(statusDotColor),
                    )
                    Text(
                        text = hostUi.name,
                        style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                        color = HudInk,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (shortBadge != null) {
                        Text(
                            text = shortBadge,
                            style = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.SemiBold),
                            color = SkyBannerAccent,
                            maxLines = 1,
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .background(BadgePillBg)
                                .padding(horizontal = 5.dp, vertical = 1.dp),
                        )
                    }
                    if (metricsSummary != null) {
                        Text(
                            text = metricsSummary,
                            style = KettuType.tag.copy(fontSize = 11.sp),
                            color = HudInkMuted,
                            maxLines = 1,
                        )
                    }
                    KettuIconView(
                        icon = KettuIcon.Activity,
                        size = 13.dp,
                        tint = if (showDiagnosticsHud) SkyBannerAccent else HudInkMuted,
                    )
                }

                Spacer(Modifier.weight(1f))

                // Multi-display switcher pill (shown when host has > 1 display).
                if (session.displays.size > 1) {
                    Box {
                        val activeNumber = (session.displays.indexOfFirst { it.index == session.activeDisplayIndex }
                            .takeIf { it >= 0 } ?: 0) + 1
                        Row(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(HudGlassBg)
                                .border(0.75.dp, HudGlassBorder, CircleShape)
                                .clickable { showDisplayMenu = true }
                                .padding(horizontal = 10.dp, vertical = 7.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Computer, size = 14.dp, tint = HudInk)
                            Text(
                                text = KettuStrings.tf("Display %lld/%lld", activeNumber, session.displays.size),
                                style = KettuType.buttonSmall,
                                color = HudInk,
                                maxLines = 1,
                            )
                        }
                        DropdownMenu(
                            expanded = showDisplayMenu,
                            onDismissRequest = { showDisplayMenu = false },
                            containerColor = Color(0xFF1A1D24),
                        ) {
                            session.displays.forEachIndexed { idx, display ->
                                val isSelected = display.index == session.activeDisplayIndex
                                val label = display.name.ifBlank {
                                    KettuStrings.tf("Display %lld", idx + 1)
                                }
                                DropdownMenuItem(
                                    text = {
                                        Column {
                                            Text(
                                                text = label,
                                                style = KettuType.rowTitle.copy(fontSize = 14.sp),
                                                color = if (isSelected) SkyBannerAccent else HudInk,
                                            )
                                            if (display.width > 0 && display.height > 0) {
                                                Text(
                                                    text = "${display.width} × ${display.height}",
                                                    style = KettuType.facts,
                                                    color = HudInkMuted,
                                                )
                                            }
                                        }
                                    },
                                    trailingIcon = if (isSelected) {
                                        { KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = SkyBannerAccent) }
                                    } else {
                                        null
                                    },
                                    onClick = {
                                        showDisplayMenu = false
                                        controller.selectDisplay(display.index)
                                        viewport = viewport.resetZoom()
                                    },
                                )
                            }
                        }
                    }
                }

                // Touch mode switcher chip (Trackpad / Direct).
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(HudGlassBg)
                        .border(0.75.dp, HudGlassBorder, CircleShape)
                        .clickable {
                            haptics.segmentTick()
                            touchMode = if (touchMode == RemoteDesktopTouchMode.TRACKPAD) {
                                RemoteDesktopTouchMode.DIRECT
                            } else {
                                RemoteDesktopTouchMode.TRACKPAD
                            }
                        }
                        .padding(horizontal = 10.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    KettuIconView(
                        icon = if (touchMode == RemoteDesktopTouchMode.TRACKPAD) KettuIcon.Cursor else KettuIcon.Hand,
                        size = 14.dp,
                        tint = HudInk,
                    )
                    Text(
                        text = if (touchMode == RemoteDesktopTouchMode.TRACKPAD) {
                            KettuStrings.t("Trackpad")
                        } else {
                            KettuStrings.t("Direct (touch)")
                        },
                        style = KettuType.buttonSmall,
                        color = HudInk,
                        maxLines = 1,
                    )
                }
            }

            // Expandable Compact Diagnostics HUD card.
            AnimatedVisibility(
                visible = showDiagnosticsHud,
                enter = expandVertically() + fadeIn(),
                exit = shrinkVertically() + fadeOut(),
            ) {
                DiagnosticsHudCard(
                    session = session,
                    onToggleLocalCursor = { enabled ->
                        haptics.toggle(enabled)
                        controller.setLocalCursor(enabled)
                    },
                    onDismiss = { showDiagnosticsHud = false },
                )
            }

            // Computer Use active agent operator banner.
            val agentOp = session.agentOperator
            AnimatedVisibility(
                visible = session.isActiveSession && agentOp != null,
                enter = fadeIn(),
                exit = fadeOut(),
            ) {
                if (agentOp != null) {
                    val agentLabel = agentOp.agentName.ifBlank { "Agent" }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(AmberBannerBg)
                            .border(0.75.dp, AmberBannerBorder, RoundedCornerShape(14.dp))
                            .padding(horizontal = 12.dp, vertical = 9.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Bot, size = 16.dp, tint = AmberBannerAccent)
                        Text(
                            text = KettuStrings.tf(
                                "%@ is using Computer Use on this computer. Taking control will pause the agent.",
                                agentLabel,
                            ),
                            style = KettuType.facts,
                            color = HudInk,
                            maxLines = 3,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }

            // Sky-blue Read-Only & Single-Controller Takeover Banner.
            AnimatedVisibility(
                visible = session.isActiveSession && session.mode == RemoteDesktopMode.VIEW,
                enter = fadeIn(),
                exit = fadeOut(),
            ) {
                val controllerName = session.activeController?.deviceName?.takeIf { it.isNotBlank() }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(SkyBannerBg)
                        .border(0.75.dp, SkyBannerBorder, RoundedCornerShape(14.dp))
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Eye, size = 16.dp, tint = SkyBannerAccent)
                    Text(
                        text = if (controllerName != null) {
                            KettuStrings.tf("Viewing read-only · %@ is controlling", controllerName)
                        } else {
                            KettuStrings.t("Viewing read-only")
                        },
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = HudInk,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(9.dp))
                            .background(SkyBannerAccent)
                            .clickable(enabled = !session.takingOver) {
                                localTouchLocked = false
                                if (controllerName != null) controller.takeOver() else controller.requestControl()
                            }
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                    ) {
                        Text(
                            text = if (controllerName != null) {
                                KettuStrings.t("Take Over")
                            } else {
                                KettuStrings.t("Control (remote desktop)")
                            },
                            style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                            color = Color(0xFF061522),
                            maxLines = 1,
                        )
                    }
                }
            }

            // Amber notice banner (e.g., uipi_blocked, permission_lost, encoder_fallback).
            AnimatedVisibility(
                visible = !session.noticeMessage.isNullOrBlank() && session.isActiveSession,
                enter = fadeIn(),
                exit = fadeOut(),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(AmberBannerBg)
                        .border(0.75.dp, AmberBannerBorder, RoundedCornerShape(14.dp))
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(9.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Alert, size = 16.dp, tint = AmberBannerAccent)
                    Text(
                        text = session.noticeMessage.orEmpty(),
                        style = KettuType.facts,
                        color = HudInk,
                        // Enough for the longest notice in English at the largest text size.
                        maxLines = 6,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    Box(
                        modifier = Modifier
                            .size(26.dp)
                            .clip(CircleShape)
                            .clickable { controller.dismissNotice() },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Close, size = 13.dp, tint = HudInkMuted)
                    }
                }
            }
        }

        // 3. Connecting / P2P / Paused / Restricted / Error / Closed overlays.
        when (val phase = session.phase) {
            is RemoteDesktopSessionUiState.Phase.Connecting -> {
                ConnectingOverlayCard(
                    text = KettuStrings.tf("Connecting to %@…", hostUi.name),
                    modifier = Modifier.align(Alignment.Center),
                )
            }

            is RemoteDesktopSessionUiState.Phase.ConnectingP2p -> {
                ConnectingOverlayCard(
                    text = KettuStrings.tf("Establishing direct P2P connection to %@…", hostUi.name),
                    modifier = Modifier.align(Alignment.Center),
                )
            }

            is RemoteDesktopSessionUiState.Phase.ReconnectingP2p -> {
                ConnectingOverlayCard(
                    text = KettuStrings.t("Direct P2P connection dropped. Reconnecting P2P…"),
                    modifier = Modifier.align(Alignment.Center),
                )
            }

            is RemoteDesktopSessionUiState.Phase.Live -> {
                if (!session.hasRenderedVideo) {
                    ConnectingOverlayCard(
                        text = KettuStrings.t("Waiting for video stream…"),
                        modifier = Modifier.align(Alignment.Center),
                    )
                }
            }

            is RemoteDesktopSessionUiState.Phase.Paused -> {
                Column(
                    modifier = Modifier
                        .align(Alignment.Center)
                        .clip(RoundedCornerShape(18.dp))
                        .background(HudGlassBg)
                        .border(0.75.dp, HudGlassBorder, RoundedCornerShape(18.dp))
                        .padding(horizontal = 24.dp, vertical = 20.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Pause, size = 24.dp, tint = HudInk)
                    Text(
                        text = KettuStrings.t("Stream paused"),
                        style = KettuType.rowTitle,
                        color = HudInk,
                    )
                }
            }

            is RemoteDesktopSessionUiState.Phase.Restricted -> {
                OfficialRelayRestrictedCard(
                    p2pReason = phase.p2pReason,
                    onClose = ::closeSessionAndExit,
                    onRetry = { controller.reconnect(bypassBackoff = true) },
                    modifier = Modifier.align(Alignment.Center),
                )
            }

            is RemoteDesktopSessionUiState.Phase.Closed -> {
                SessionEndedCard(
                    isClosed = true,
                    headline = KettuStrings.t("Remote desktop disconnected"),
                    detail = localizedClosedReason(phase.reason, hostUi.name),
                    onClose = ::closeSessionAndExit,
                    onReconnect = { controller.reconnect(bypassBackoff = true) },
                    modifier = Modifier.align(Alignment.Center),
                )
            }

            is RemoteDesktopSessionUiState.Phase.Failed -> {
                SessionEndedCard(
                    isClosed = false,
                    headline = KettuStrings.t("Couldn't connect to remote desktop"),
                    detail = phase.message,
                    onClose = ::closeSessionAndExit,
                    onReconnect = { controller.reconnect(bypassBackoff = true) },
                    modifier = Modifier.align(Alignment.Center),
                )
            }
        }

        // 4. Collapsible Floating Dark Glass Toolbar.
        if (session.phase is RemoteDesktopSessionUiState.Phase.Live && session.viewerId != null) {
            RemoteDesktopFloatingToolbar(
                expanded = toolbarExpanded,
                onExpandedChange = { toolbarExpanded = it },
                isMacHost = isMacHost,
                canControl = canControl,
                touchLocked = localTouchLocked,
                onToggleTouchLock = {
                    val nextLocked = !localTouchLocked
                    haptics.toggle(nextLocked)
                    localTouchLocked = nextLocked
                },
                quality = session.quality,
                onSelectQuality = { nextQuality -> controller.setQuality(nextQuality) },
                zoom = viewport.zoom,
                onResetZoom = { viewport = viewport.resetZoom() },
                stickyModifiers = stickyModifiers,
                onStickyModifiersChange = { stickyModifiers = it },
                onSendKey = ::handleSendKey,
                onPasteFromPhone = controller::pasteFromPhone,
                onSendText = { text -> controller.sendInput(RemoteDesktopInputEvent.Text(text)) },
                onDisconnect = ::closeSessionAndExit,
                modifier = Modifier.align(Alignment.BottomCenter),
            )
        }
    }
}

@Composable
private fun ConnectingOverlayCard(
    text: String,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier
            .widthIn(max = 310.dp)
            .padding(horizontal = 24.dp)
            .clip(RoundedCornerShape(18.dp))
            .background(HudGlassBg)
            .border(0.75.dp, HudGlassBorder, RoundedCornerShape(18.dp))
            .padding(horizontal = 24.dp, vertical = 20.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        DotMatrix(size = 24.dp, color = SkyBannerAccent, animated = true)
        Text(
            text = text,
            style = KettuType.rowTitle,
            color = HudInk,
            textAlign = TextAlign.Center,
        )
    }
}

@Composable
private fun OfficialRelayRestrictedCard(
    p2pReason: P2pFailureReason?,
    onClose: () -> Unit,
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val diagnosis = p2pDiagnosisText(p2pReason)
    Column(
        modifier = modifier
            .widthIn(max = 360.dp)
            .padding(horizontal = 20.dp)
            .clip(RoundedCornerShape(20.dp))
            .background(HudGlassBg)
            .border(0.75.dp, HudGlassBorder, RoundedCornerShape(20.dp))
            .padding(20.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuIconView(
            icon = KettuIcon.Shield,
            size = 28.dp,
            tint = AmberBannerAccent,
        )
        Text(
            text = KettuStrings.t("Direct, Official, or Self-Hosted Path Required"),
            style = KettuType.navTitle,
            color = HudInk,
            textAlign = TextAlign.Center,
        )
        Text(
            text = KettuStrings.t("Community Sponsored Pool and main relay servers do not carry Remote Desktop video traffic."),
            style = KettuType.facts,
            color = HudInkMuted,
            textAlign = TextAlign.Center,
        )
        if (diagnosis != null) {
            Text(
                text = diagnosis,
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = AmberBannerAccent,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(AmberBannerAccent.copy(alpha = 0.14f))
                    .padding(horizontal = 10.dp, vertical = 8.dp),
            )
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 2.dp),
            verticalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Text(
                text = KettuStrings.t("How to connect:"),
                style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                color = HudInk,
            )
            GuidanceBullet(KettuStrings.t("Connect on the same LAN or over a VPN for direct access."))
            GuidanceBullet(KettuStrings.t("Enable Official Relay on this computer for cross-network Remote Desktop fallback."))
            GuidanceBullet(KettuStrings.t("Deploy a self-hosted kettu-relay for cross-network Remote Desktop streaming."))
        }
        Spacer(Modifier.height(4.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            KettuButton(
                text = KettuStrings.t("Close"),
                style = KettuButtonStyle.Subtle,
                compact = true,
                onClick = onClose,
            )
            KettuButton(
                text = KettuStrings.t("Retry"),
                icon = KettuIcon.Refresh,
                compact = true,
                onClick = onRetry,
            )
        }
    }
}

@Composable
private fun GuidanceBullet(text: String) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Text(
            text = "•",
            style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
            color = HudInkMuted,
        )
        Text(
            text = text,
            style = KettuType.facts,
            color = HudInkMuted,
            modifier = Modifier.weight(1f),
        )
    }
}

@Composable
private fun SessionEndedCard(
    isClosed: Boolean,
    headline: String,
    detail: String,
    onClose: () -> Unit,
    onReconnect: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Column(
        modifier = modifier
            .widthIn(max = 360.dp)
            .padding(horizontal = 24.dp)
            .clip(RoundedCornerShape(20.dp))
            .background(HudGlassBg)
            .border(0.75.dp, HudGlassBorder, RoundedCornerShape(20.dp))
            .padding(20.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuIconView(
            icon = if (isClosed) KettuIcon.Power else KettuIcon.AlertCircle,
            size = 28.dp,
            tint = if (isClosed) AmberBannerAccent else colors.dangerStrong,
        )
        Text(
            text = headline,
            style = KettuType.navTitle,
            color = HudInk,
            textAlign = TextAlign.Center,
        )
        if (detail.isNotBlank()) {
            Text(
                text = detail,
                style = KettuType.facts,
                color = HudInkMuted,
                textAlign = TextAlign.Center,
            )
        }
        Spacer(Modifier.height(4.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            KettuButton(
                text = KettuStrings.t("Close"),
                style = KettuButtonStyle.Subtle,
                compact = true,
                onClick = onClose,
            )
            KettuButton(
                text = KettuStrings.t("Reconnect"),
                icon = KettuIcon.Refresh,
                compact = true,
                onClick = onReconnect,
            )
        }
    }
}

@Composable
private fun DiagnosticsHudCard(
    session: RemoteDesktopSessionUiState,
    onToggleLocalCursor: (Boolean) -> Unit,
    onDismiss: () -> Unit,
) {
    Column(
        modifier = Modifier
            .widthIn(max = 380.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(HudGlassBg)
            .border(0.75.dp, HudGlassBorder, RoundedCornerShape(16.dp))
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                KettuIconView(icon = KettuIcon.Activity, size = 14.dp, tint = SkyBannerAccent)
                Text(
                    text = KettuStrings.t("Stream diagnostics"),
                    style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                    color = HudInk,
                )
            }
            Box(
                modifier = Modifier
                    .size(24.dp)
                    .clip(CircleShape)
                    .clickable(onClick = onDismiss),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Close, size = 13.dp, tint = HudInkMuted)
            }
        }

        // Two-column compact metrics grid.
        DiagnosticsRow(
            leftLabel = KettuStrings.t("Transport"),
            leftValue = routeDisplayName(session.routeKind),
            rightLabel = KettuStrings.t("E2E RTT"),
            rightValue = formatMs(session.displayRttMs),
        )
        DiagnosticsRow(
            leftLabel = KettuStrings.t("Encode"),
            leftValue = formatEncodeCell(session),
            rightLabel = KettuStrings.t("Decode"),
            rightValue = formatMs(session.displayDecodeMs),
        )
        DiagnosticsRow(
            leftLabel = KettuStrings.t("Frame rate"),
            leftValue = formatFps(session.displayFps),
            rightLabel = KettuStrings.t("Bitrate"),
            rightValue = formatBitrate(session.displayBitrateBps),
        )
        DiagnosticsRow(
            leftLabel = KettuStrings.t("Est. bandwidth"),
            leftValue = formatBitrate(session.displayEstimatedBandwidthBps),
            rightLabel = KettuStrings.t("Resolution"),
            rightValue = formatResolution(session),
        )
        DiagnosticsRow(
            leftLabel = KettuStrings.t("IDR / min"),
            leftValue = "${session.displayIdrPerMin}",
            rightLabel = KettuStrings.t("Dropped frames"),
            rightValue = "${session.displayDroppedFrames}",
        )

        if (session.isBinaryDataLane) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = KettuStrings.t("Local cursor"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = HudInk,
                )
                Switch(
                    checked = session.localCursorPreferred,
                    onCheckedChange = onToggleLocalCursor,
                    colors = SwitchDefaults.colors(
                        checkedThumbColor = Color.White,
                        checkedTrackColor = SkyBannerAccent,
                        uncheckedThumbColor = HudInkMuted,
                        uncheckedTrackColor = Color(0x33FFFFFF),
                    ),
                )
            }
        }
    }
}

@Composable
private fun DiagnosticsRow(
    leftLabel: String,
    leftValue: String,
    rightLabel: String,
    rightValue: String,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        DiagnosticsCell(label = leftLabel, value = leftValue, modifier = Modifier.weight(1f))
        DiagnosticsCell(label = rightLabel, value = rightValue, modifier = Modifier.weight(1f))
    }
}

@Composable
private fun DiagnosticsCell(
    label: String,
    value: String,
    modifier: Modifier = Modifier,
) {
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(1.dp)) {
        Text(
            text = label,
            style = KettuType.tag.copy(fontSize = 10.sp),
            color = HudInkMuted,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            text = value,
            style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
            color = HudInk,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun ImmersiveSystemBarsEffect(context: Context) {
    val activity = remember(context) { context.findActivity() }
    DisposableEffect(activity) {
        val window = activity?.window
        if (window != null) {
            val controller = WindowCompat.getInsetsController(window, window.decorView)
            controller.systemBarsBehavior =
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller.hide(WindowInsetsCompat.Type.systemBars())
        }
        onDispose {
            if (window != null) {
                val controller = WindowCompat.getInsetsController(window, window.decorView)
                controller.show(WindowInsetsCompat.Type.systemBars())
            }
        }
    }
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

private fun formatMetricsSummary(session: RemoteDesktopSessionUiState): String? {
    val parts = ArrayList<String>(3)
    val rtt = session.displayRttMs
    val decode = session.displayDecodeMs
    if (rtt != null) {
        parts.add("${maxOf(1, rtt.roundToInt())} ms")
    } else if (decode != null) {
        parts.add("${maxOf(1, decode.roundToInt())} ms")
    }
    val fps = session.displayFps
    if (fps != null && fps > 0.0) {
        parts.add("${fps.roundToInt()} fps")
    } else if (
        session.phase is RemoteDesktopSessionUiState.Phase.Connecting ||
        session.phase is RemoteDesktopSessionUiState.Phase.ConnectingP2p ||
        session.phase is RemoteDesktopSessionUiState.Phase.ReconnectingP2p
    ) {
        parts.add(KettuStrings.t("Connecting…"))
    }
    if (session.usingJpegFallback) {
        parts.add("JPEG")
    }
    return parts.takeIf { it.isNotEmpty() }?.joinToString(" · ")
}

private fun shortRouteBadge(route: RemoteDesktopRouteKind?): String? = when (route) {
    RemoteDesktopRouteKind.LAN_DIRECT -> KettuStrings.t("LAN")
    RemoteDesktopRouteKind.DIRECT -> KettuStrings.t("Direct")
    RemoteDesktopRouteKind.P2P -> "P2P"
    RemoteDesktopRouteKind.OWN_RELAY -> KettuStrings.t("Own Relay")
    RemoteDesktopRouteKind.OFFICIAL_RELAY -> KettuStrings.t("Official")
    RemoteDesktopRouteKind.SSH -> "SSH"
    RemoteDesktopRouteKind.LOCAL -> KettuStrings.t("Local")
    RemoteDesktopRouteKind.RELAY -> KettuStrings.t("Relay")
    null -> null
}

private fun routeDisplayName(route: RemoteDesktopRouteKind?): String = when (route) {
    RemoteDesktopRouteKind.LAN_DIRECT -> KettuStrings.t("LAN Direct")
    RemoteDesktopRouteKind.DIRECT -> KettuStrings.t("Direct")
    RemoteDesktopRouteKind.P2P -> KettuStrings.t("P2P Direct")
    RemoteDesktopRouteKind.OWN_RELAY -> KettuStrings.t("Self-Hosted Relay")
    RemoteDesktopRouteKind.OFFICIAL_RELAY -> KettuStrings.t("Official Relay")
    RemoteDesktopRouteKind.SSH -> "SSH"
    RemoteDesktopRouteKind.LOCAL -> KettuStrings.t("Local")
    RemoteDesktopRouteKind.RELAY -> KettuStrings.t("Relay")
    null -> "—"
}

private fun formatMs(value: Double?): String {
    if (value == null || !value.isFinite() || value < 0.0) return "—"
    return "${maxOf(0, value.roundToInt())} ms"
}

private fun formatFps(value: Double?): String {
    if (value == null || !value.isFinite() || value <= 0.0) return "—"
    return "${value.roundToInt()} fps"
}

private fun formatBitrate(bps: Double?): String {
    if (bps == null || !bps.isFinite() || bps <= 0.0) return "—"
    return if (bps >= 1_000_000.0) {
        String.format(Locale.US, "%.1f Mbps", bps / 1_000_000.0)
    } else {
        String.format(Locale.US, "%.0f Kbps", bps / 1_000.0)
    }
}

private fun formatEncodeCell(session: RemoteDesktopSessionUiState): String {
    val hwLabel = if (session.displayHardwareEncoded) KettuStrings.t("HW") else KettuStrings.t("SW")
    val ms = session.displayEncodeMs
    return if (ms != null) "$hwLabel · ${maxOf(0, ms.roundToInt())} ms" else hwLabel
}

private fun formatResolution(session: RemoteDesktopSessionUiState): String {
    val stats = session.sessionStats
    if (stats != null && stats.width > 0 && stats.height > 0) {
        return "${stats.width}×${stats.height}"
    }
    if (session.videoWidth > 0 && session.videoHeight > 0) {
        return "${session.videoWidth}×${session.videoHeight}"
    }
    return "—"
}

private fun p2pDiagnosisText(reason: P2pFailureReason?): String? = when (reason) {
    P2pFailureReason.SYMMETRIC_NAT -> KettuStrings.t(
        "Symmetric NAT detected on this network (external port mappings vary across STUN servers), preventing direct P2P hole-punching.",
    )
    P2pFailureReason.UDP_BLOCKED -> KettuStrings.t(
        "UDP traffic appears to be blocked by a firewall or network policy (no STUN responses were received).",
    )
    P2pFailureReason.TIMEOUT -> KettuStrings.t(
        "Direct P2P connection timed out before both sides could reach each other.",
    )
    P2pFailureReason.ICE_FAILED -> KettuStrings.t(
        "Could not establish a direct P2P path between this device and the host.",
    )
    P2pFailureReason.RATE_LIMITED -> KettuStrings.t(
        "Too many P2P attempts in a short period. Wait a moment and try again.",
    )
    P2pFailureReason.UNSUPPORTED -> KettuStrings.t(
        "Direct P2P is unavailable on this host or client. Update Kettu on both sides or use another direct path.",
    )
    P2pFailureReason.CLOSED, null -> null
}

internal fun localizedNoticeMessage(code: String, hostName: String): String = when (code) {
    "screen_saver_view_only" -> KettuStrings.tf(
        "The screen saver on %@ is on. This phone only watches, so Kettu leaves it on. The picture appears by itself when it ends.",
        hostName,
    )
    "screen_saver_protected" -> KettuStrings.tf(
        "The screen saver on %@ is on and asks for a sign-in there, so Kettu can’t close it. The picture appears by itself once someone signs in.",
        hostName,
    )
    "screen_saver_active" -> KettuStrings.tf(
        "The screen saver on %@ is on and Kettu couldn’t close it. The picture appears by itself when it ends.",
        hostName,
    )
    "screen_locked" -> KettuStrings.tf("%@ is locked. Unlock it at the computer itself.", hostName)
    "uipi_blocked" -> KettuStrings.t(
        "Windows blocked input to an elevated administrator window. Interact with it on the computer directly.",
    )
    "permission_lost" -> KettuStrings.t(
        "Screen Recording or Accessibility permission was revoked on the computer.",
    )
    "encoder_fallback" -> KettuStrings.t(
        "Hardware video encoder is unavailable; switched to compatibility encoding.",
    )
    "display_waiting" -> KettuStrings.t("Waiting for this display's picture…")
    else -> KettuStrings.t(
        "The computer sent a notice this version of the app doesn't know yet. Update the app to see it.",
    )
}

private fun localizedClosedReason(reason: String, hostName: String): String = when (reason) {
    "kicked_by_owner" -> KettuStrings.tf("Disconnected from the computer on %@.", hostName)
    "disabled" -> KettuStrings.tf("Remote Desktop was turned off on %@.", hostName)
    "plugin_stopped" -> KettuStrings.tf("The Remote Desktop service stopped on %@.", hostName)
    else -> KettuStrings.tf("Connection to %@ ended.", hostName)
}
