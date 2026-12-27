package cn.sparkon.tutti.ui.live

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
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
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.main.RegisterTabletWorkbenchHeader
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import sh.kettu.kit.client.handBackComputer
import sh.kettu.kit.client.hostSettings
import sh.kettu.kit.client.stopComputer
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.ComputerUse
import sh.kettu.kit.model.setComputerUseEnabled
import sh.kettu.kit.model.takeOverComputer

// ============================================================================
// Dedicated Computer-Use Live Stream Page (D4 / `g6-live` & iOS ComputerLiveView)
// ============================================================================

/**
 * Dedicated session Computer-use live surface:
 * - Active state: app header with [LiveStatusPill], framed app window on [SurfaceDiagonalTray]
 *   with [SurfaceOuterHalo], live action + elapsed capsule, privacy note, tap-guard bubble,
 *   and bottom [SurfaceOperatorCard] with separated `Stop using` and `Take over` / `Hand back`.
 * - Idle state: `<Agent> isn't using the computer`, optional `Last used` row, and D2 owner-editable
 *   `Computer use on <Host>` toggle using Kettu blue [KettuSwitch].
 */
@Composable
fun ComputerLiveScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    onBack: () -> Unit,
    embedded: Boolean = false,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    val hostUi by host.state.collectAsState()
    val session = remember(host.id, sessionRef.sessionId) { host.sessionModel(sessionRef.sessionId) }
    val sessionUi by session.state.collectAsState()
    val summary = remember(hostUi.sessions, sessionRef.sessionId) {
        hostUi.sessions.firstOrNull { it.id == sessionRef.sessionId }
    }
    val agentName = remember(summary?.agentId, sessionUi.summary?.agentId, hostUi.agents) {
        hostUi.agentName(summary?.agentId ?: sessionUi.summary?.agentId)
    }

    val liveComputer: ComputerUse? = sessionUi.thread?.session?.computer
    var lastUsedApp by remember(host.id, sessionRef.sessionId) { mutableStateOf<String?>(null) }
    var activeSinceMs by remember(host.id, sessionRef.sessionId) { mutableLongStateOf(0L) }
    var elapsedSec by remember(host.id, sessionRef.sessionId) { mutableLongStateOf(0L) }
    var localTakenOver by remember(host.id, sessionRef.sessionId, liveComputer?.app, liveComputer?.control) {
        mutableStateOf(false)
    }

    var computerUseEnabled by remember(host.id) { mutableStateOf<Boolean?>(null) }
    var togglingSetting by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var showTapGuard by remember { mutableStateOf(false) }

    LaunchedEffect(liveComputer?.app) {
        val currentApp = liveComputer?.app
        if (!currentApp.isNullOrBlank()) {
            lastUsedApp = currentApp
            if (activeSinceMs == 0L) activeSinceMs = System.currentTimeMillis()
        } else {
            activeSinceMs = 0L
            localTakenOver = false
        }
    }

    LaunchedEffect(activeSinceMs) {
        if (activeSinceMs <= 0L) {
            elapsedSec = 0L
            return@LaunchedEffect
        }
        while (isActive) {
            elapsedSec = ((System.currentTimeMillis() - activeSinceMs) / 1000L).coerceAtLeast(0L)
            delay(1000)
        }
    }

    LaunchedEffect(host.id) {
        runCatching { host.client.hostSettings() }
            .onSuccess { settings ->
                computerUseEnabled = settings.computerUse?.enabled
            }
    }

    LaunchedEffect(showTapGuard) {
        if (showTapGuard) {
            delay(2200)
            showTapGuard = false
        }
    }

    val isUsing = liveComputer != null && !liveComputer.app.isNullOrBlank()
    val control = when {
        !isUsing -> SurfaceControlState.IDLE
        liveComputer?.heldByYou == true || (liveComputer?.control == null && localTakenOver) -> SurfaceControlState.YOU
        else -> SurfaceControlState.AGENT
    }

    RegisterTabletWorkbenchHeader(
        enabled = embedded,
        subtitle = hostUi.name.takeIf { it.isNotBlank() },
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(if (isUsing) colors.app else colors.desk)
            .navigationBarsPadding()
            .imePadding(),
    ) {
        if (!embedded) {
            SecondaryTopBar(
                title = KettuStrings.t("Computer"),
                subtitle = hostUi.name,
                onBack = onBack,
            )
        }

        if (!isUsing) {
            // Idle state: Not in use + Last used + D2 owner-editable Computer use switch
            Column(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp, vertical = 24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Spacer(Modifier.height(48.dp))
                Box(
                    modifier = Modifier
                        .size(60.dp)
                        .clip(RoundedCornerShape(18.dp))
                        .background(colors.card)
                        .border(0.5.dp, colors.line, RoundedCornerShape(18.dp)),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Cursor, size = 28.dp, tint = colors.ink2)
                }
                Spacer(Modifier.height(14.dp))
                Text(
                    text = KettuStrings.tf("%@ isn’t using the computer", agentName),
                    style = KettuType.navTitle,
                    color = colors.ink,
                    textAlign = TextAlign.Center,
                )
                Spacer(Modifier.height(6.dp))
                Text(
                    text = KettuStrings.tf(
                        "When an agent in this session uses an app on %@, that one window shows here live, and you can take over.",
                        hostUi.name,
                    ),
                    style = KettuType.facts,
                    color = colors.ink3,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(horizontal = 12.dp),
                )

                Spacer(Modifier.height(28.dp))

                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                    if (lastUsedApp != null) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Clock, size = 18.dp, tint = colors.ink3)
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = KettuStrings.tf("Last used %@", lastUsedApp!!),
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.t("Stopped using the computer"),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle, modifier = Modifier.padding(start = 42.dp))
                    }

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Cursor, size = 18.dp, tint = colors.iconInk)
                        Text(
                            text = KettuStrings.tf("Computer use on %@", hostUi.name),
                            style = KettuType.rowTitle,
                            color = colors.ink,
                            modifier = Modifier.weight(1f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (computerUseEnabled != null) {
                            KettuSwitch(
                                checked = computerUseEnabled == true,
                                enabled = !togglingSetting,
                                label = KettuStrings.tf("Computer use on %@", hostUi.name),
                                onCheckedChange = { next ->
                                    togglingSetting = true
                                    scope.launch {
                                        try {
                                            val updated = host.client.setComputerUseEnabled(next)
                                            computerUseEnabled = updated.computerUse?.enabled ?: next
                                        } catch (e: HostRpcException) {
                                            app.showToast(e.message ?: KettuStrings.t("Couldn't change Computer use"))
                                        } catch (e: Throwable) {
                                            app.showToast(e.message ?: KettuStrings.t("Couldn't change Computer use"))
                                        } finally {
                                            togglingSetting = false
                                        }
                                    }
                                },
                            )
                        } else {
                            Text(
                                text = KettuStrings.t("Off"),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    }
                }

                Spacer(Modifier.height(10.dp))
                Text(
                    text = KettuStrings.t(
                        "Only one session uses the computer at a time. Its owner can change Computer use from here; system permissions stay on the computer itself.",
                    ),
                    style = KettuType.tag,
                    color = colors.ink3,
                    modifier = Modifier.padding(horizontal = 8.dp),
                )
            }
        } else {
            val activeApp = liveComputer!!.app!!
            val actionLabel = when (liveComputer.action) {
                "read" -> KettuStrings.t("Reading window")
                "act" -> KettuStrings.t("Working in app")
                else -> KettuStrings.t("Using app")
            }

            // App context header row
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.card)
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(28.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(colors.primaryBg),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Computer, size = 16.dp, tint = colors.primaryInk)
                }
                Text(
                    text = activeApp,
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                LiveStatusPill()
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

            // Window stage on diagonal tray with outer halo
            SurfaceDiagonalTray(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(horizontal = 18.dp, vertical = 18.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    SurfaceOuterHalo(
                        control = control,
                        cornerRadius = 16.dp,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(250.dp)
                            .pointerInput(control) {
                                detectTapGestures {
                                    if (control == SurfaceControlState.AGENT) {
                                        showTapGuard = true
                                    }
                                }
                            },
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .background(colors.card),
                        ) {
                            // Window titlebar chrome
                            Column(modifier = Modifier.fillMaxSize()) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .background(colors.subtle)
                                        .padding(horizontal = 12.dp, vertical = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    repeat(3) {
                                        Box(modifier = Modifier.size(8.dp).clip(CircleShape).background(colors.lineStrong))
                                    }
                                    Spacer(Modifier.weight(1f))
                                    Text(
                                        text = activeApp,
                                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                        color = colors.ink2,
                                        maxLines = 1,
                                    )
                                    Spacer(Modifier.weight(1f))
                                }
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                Box(
                                    modifier = Modifier
                                        .weight(1f)
                                        .fillMaxWidth()
                                        .padding(20.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Column(
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        if (control == SurfaceControlState.AGENT) {
                                            TurnDots(size = 20.dp, color = colors.paneAgent, animated = true)
                                        } else {
                                            KettuIconView(icon = KettuIcon.Hand, size = 26.dp, tint = colors.paneYou)
                                        }
                                        Text(
                                            text = if (control == SurfaceControlState.YOU) {
                                                KettuStrings.tf("You have control of %@", activeApp)
                                            } else {
                                                KettuStrings.tf("%@ is active on %@", activeApp, hostUi.name)
                                            },
                                            style = KettuType.rowTitle,
                                            color = colors.ink,
                                            textAlign = TextAlign.Center,
                                        )
                                        Text(
                                            text = if (control == SurfaceControlState.YOU) {
                                                KettuStrings.t("Agent actions are paused while you work on the computer.")
                                            } else {
                                                actionLabel
                                            },
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            textAlign = TextAlign.Center,
                                        )
                                    }
                                    if (control == SurfaceControlState.AGENT) {
                                        AgentPointerBadge(
                                            agentName = agentName,
                                            modifier = Modifier.align(Alignment.BottomEnd),
                                        )
                                    }
                                }
                            }
                        }
                    }

                    Spacer(Modifier.height(14.dp))

                    // Current action + elapsed capsule
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, CircleShape)
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                    ) {
                        if (control == SurfaceControlState.AGENT) {
                            TurnDots(size = 12.dp, color = colors.paneAgent, animated = true)
                        } else {
                            KettuIconView(icon = KettuIcon.Hand, size = 13.dp, tint = colors.paneYou)
                        }
                        Text(
                            text = if (control == SurfaceControlState.YOU) KettuStrings.t("Paused for you") else actionLabel,
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                        )
                        if (elapsedSec > 0L) {
                            val mins = elapsedSec / 60L
                            val secs = elapsedSec % 60L
                            val fmt = if (mins > 0L) "${mins}m ${secs.toString().padStart(2, '0')}s" else "${secs}s"
                            Text(text = "· $fmt", style = KettuType.tag, color = colors.ink3)
                        }
                    }

                    Spacer(Modifier.height(10.dp))

                    // Privacy note
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier.padding(horizontal = 12.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Eye, size = 14.dp, tint = colors.ink3)
                        Text(
                            text = KettuStrings.tf(
                                "Only the window %@ uses shows here. Your other windows stay out of it.",
                                agentName,
                            ),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                }

                SurfaceTapGuardBubble(
                    visible = showTapGuard,
                    message = KettuStrings.t("Take over to click and type in it yourself"),
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(bottom = 12.dp),
                )
            }

            // Bottom operator control card: separated Stop using + Take over / Hand back
            SurfaceOperatorCard(
                control = control,
                title = if (control == SurfaceControlState.YOU) {
                    KettuStrings.tf("You're using %@", activeApp)
                } else {
                    KettuStrings.tf("%@ is using %@", agentName, activeApp)
                },
                subtitle = if (control == SurfaceControlState.YOU) {
                    KettuStrings.t("Tap Hand back when you're done")
                } else {
                    KettuStrings.t("Take over to click and type in it yourself")
                },
                stopLabel = KettuStrings.t("Stop using"),
                busy = busy,
                onStop = {
                    busy = true
                    scope.launch {
                        runCatching { host.client.stopComputer(sessionRef.sessionId) }
                            .onFailure { err -> app.showToast(err.message ?: KettuStrings.t("Couldn't stop computer use")) }
                        busy = false
                    }
                },
                onTakeOver = {
                    busy = true
                    scope.launch {
                        runCatching {
                            host.client.takeOverComputer(sessionRef.sessionId)
                            localTakenOver = true
                        }.onFailure { err ->
                            app.showToast(err.message ?: KettuStrings.t("Couldn't take over"))
                        }
                        busy = false
                    }
                },
                onHandBack = {
                    busy = true
                    scope.launch {
                        runCatching {
                            host.client.handBackComputer(sessionRef.sessionId)
                            localTakenOver = false
                        }.onFailure { err ->
                            app.showToast(err.message ?: KettuStrings.t("Couldn't hand back"))
                        }
                        busy = false
                    }
                },
            )
        }
    }
}
