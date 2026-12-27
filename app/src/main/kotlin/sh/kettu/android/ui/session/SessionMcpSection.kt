package cn.sparkon.tutti.ui.session

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.app.SessionModel
import cn.sparkon.tutti.app.failureWords
import cn.sparkon.tutti.system.copySensitiveText
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.SiteIconBadge
import cn.sparkon.tutti.ui.hosts.HostBanner
import cn.sparkon.tutti.ui.marketplace.ReopenBrowserOutcome
import cn.sparkon.tutti.ui.marketplace.executeMarketOpenConnect
import cn.sparkon.tutti.ui.marketplace.extractOAuthDisplayDomain
import cn.sparkon.tutti.ui.marketplace.pendingLoginIdFor
import cn.sparkon.tutti.ui.marketplace.rememberPendingMcpLoginHandle
import sh.kettu.kit.client.acceptSessionMcpTools
import sh.kettu.kit.client.marketConnect
import sh.kettu.kit.client.marketConnections
import sh.kettu.kit.client.marketplace
import sh.kettu.kit.client.sessionMcpInsight
import sh.kettu.kit.client.sessionMcpServer
import sh.kettu.kit.client.sessionMcpServers
import sh.kettu.kit.client.sessionMcpToolDiff
import sh.kettu.kit.model.ConnectStart
import sh.kettu.kit.model.MarketConnection
import sh.kettu.kit.model.MarketConnectionChange
import sh.kettu.kit.model.MarketServer
import sh.kettu.kit.model.SessionMcpAction
import sh.kettu.kit.model.SessionMcpRunState
import sh.kettu.kit.model.SessionMcpServer
import sh.kettu.kit.model.SessionMcpServerInsight
import sh.kettu.kit.model.SessionMcpToolChanges
import sh.kettu.kit.model.SessionMcpToolDiff
import sh.kettu.kit.model.SessionMcpToolInfo
import sh.kettu.kit.model.SessionMcpToolsChange
import sh.kettu.kit.model.formatSessionMcpTokens
import java.text.DateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs

// ============================================================================
// Session info MCP servers section, live "Use now" apply banner, server detail
// sheet, held tool-change review sheet, and device OAuth sign-in sheet
// (1:1 parity with iOS SessionMcpSection.swift & McpToolReview.swift)
// ============================================================================

/** Pure presentation helper for joining changed server names naturally in EN / zh-Hans. */
internal fun formatChangedServerList(names: List<String>, isChinese: Boolean = KettuStrings.isChinese()): String =
    when (names.size) {
        0 -> ""
        1 -> names[0]
        2 -> if (isChinese) "${names[0]} 和 ${names[1]}" else "${names[0]} and ${names[1]}"
        else -> if (isChinese) {
            names.dropLast(1).joinToString("、") + " 和 " + names.last()
        } else {
            names.dropLast(1).joinToString(", ") + ", and " + names.last()
        }
    }

/** Pure presentation helper for a server's secondary facts tail ("· 41 tools · ~0.3k tokens / turn"). */
internal fun formatSessionMcpFactsTail(
    server: SessionMcpServer,
    computerName: String,
    signsInHere: Boolean,
): String {
    val parts = buildList {
        if (server.state is SessionMcpRunState.NeedsSignIn && !signsInHere && !server.project) {
            add(KettuStrings.tf("Sign in on %@", computerName))
        }
        server.tools?.let { add(KettuStrings.tf("%lld tools", it)) }
        server.tokens?.let { add(KettuStrings.tf("~%@ tokens / turn", formatSessionMcpTokens(it))) }
    }
    return parts.joinToString(" ") { "· $it" }
}

/**
 * Session info's MCP servers section:
 * - Active library and project MCP servers with live status, favicon/tile, tool count, and token cost
 * - Live "MCP servers changed" + "Use now" apply banner when `session.mcpChanged` is non-empty
 * - Tapping a server opens [SessionMcpServerSheet]; Review opens [SessionMcpToolReviewSheet]
 * - Hidden while there are no servers and no pending library changes.
 */
@Composable
fun SessionMcpSection(
    sessionModel: SessionModel,
    host: HostModel,
    onDismissSheet: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val sessionState by sessionModel.state.collectAsState()
    val hostState by host.state.collectAsState()

    val view = sessionState.sessionView
    val sessionId = view?.id ?: sessionModel.ref.sessionId
    val changed = view?.mcpChanged.orEmpty()
    val idle = !sessionState.isRunning
    val connected = host.isOnline

    var servers by remember(sessionId) { mutableStateOf<List<SessionMcpServer>?>(null) }
    var keptById by remember(host.id) { mutableStateOf<Map<String, MarketServer>>(emptyMap()) }
    var flowsById by remember(host.id) { mutableStateOf<Map<String, String>>(emptyMap()) }
    var applying by remember(sessionId) { mutableStateOf(false) }
    var busyServerId by remember(sessionId) { mutableStateOf<String?>(null) }
    var failure by remember(sessionId) { mutableStateOf<String?>(null) }
    var inspectedServer by remember(sessionId) { mutableStateOf<SessionMcpServer?>(null) }
    var reviewingServer by remember(sessionId) { mutableStateOf<SessionMcpServer?>(null) }
    var signingInServer by remember(sessionId) { mutableStateOf<MarketServer?>(null) }

    suspend fun reloadServers() {
        if (!host.isOnline) return
        runCatching { host.client.sessionMcpServers(sessionId) }
            .onSuccess { list ->
                servers = list
                inspectedServer?.let { current ->
                    inspectedServer = list.firstOrNull { it.serverId == current.serverId }
                }
            }
            .onFailure { err ->
                if (err is CancellationException) throw err
                if (servers == null) servers = emptyList()
            }
    }

    suspend fun reloadLibrary() {
        if (!host.isOnline) return
        runCatching { host.client.marketplace() }
            .onSuccess { library ->
                val map = library.mcp.associateBy { it.id }
                keptById = map
                flowsById = map.mapNotNull { (id, srv) -> srv.spec.oauthFlow?.let { id to it } }.toMap()
            }
            .onFailure { err ->
                if (err is CancellationException) throw err
            }
    }

    LaunchedEffect(sessionId, connected) {
        if (connected) {
            launch { reloadServers() }
            launch { reloadLibrary() }
        }
    }

    LaunchedEffect(sessionId, changed, idle, sessionState.mcpEventRevision) {
        if (connected) {
            reloadServers()
        }
    }

    // Live-follow host MCP tool/check/connection events while Session info is open.
    LaunchedEffect(sessionId, host.id) {
        host.channel.events.collect { ev ->
            val relevant = SessionMcpToolsChange.fromEvent(ev.payload) != null ||
                ev.name == "market.connectionChanged" ||
                ev.name == "market.mcpCheckChanged"
            if (relevant) {
                reloadServers()
            }
        }
    }

    fun runServerAction(server: SessionMcpServer, action: SessionMcpAction) {
        scope.launch {
            busyServerId = server.serverId
            try {
                host.client.sessionMcpServer(sessionId, server.serverId, action)
                failure = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                failure = "${server.name}: ${failureWords(e, hostState.name)}"
            } finally {
                busyServerId = null
            }
            reloadServers()
        }
    }

    val list = servers.orEmpty()
    if (changed.isEmpty() && list.isEmpty()) return

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)

        // Header: MCP icon + "MCP servers N" + trailing "Manage"
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            KettuIconView(icon = KettuIcon.Mcp, size = 15.dp, tint = colors.ink2)
            Row(
                modifier = Modifier.weight(1f),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Text(
                    text = KettuStrings.t("MCP servers"),
                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                    color = colors.ink,
                )
                if (servers != null) {
                    Text(
                        text = list.size.toString(),
                        style = KettuType.facts.copy(fontSize = 14.sp),
                        color = colors.ink3,
                    )
                }
            }
            Text(
                text = KettuStrings.t("Manage"),
                style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                color = colors.primaryInk,
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable {
                        onDismissSheet()
                        onNavigate(AppRoute.Marketplace(host.id, MarketTabKind.Installed))
                    }
                    .padding(horizontal = 4.dp, vertical = 2.dp),
            )
        }

        if (list.isNotEmpty()) {
            Column(modifier = Modifier.fillMaxWidth()) {
                list.forEachIndexed { idx, server ->
                    val signsInHere = flowsById[server.serverId] == "device"
                    SessionMcpRow(
                        server = server,
                        computerName = hostState.name,
                        signsInHere = signsInHere,
                        first = idx == 0,
                        connected = connected,
                        busy = busyServerId == server.serverId,
                        onOpenDetail = { inspectedServer = server },
                        onReview = { reviewingServer = server },
                        onSignIn = { signingInServer = keptById[server.serverId] },
                        onReconnect = { runServerAction(server, SessionMcpAction.RECONNECT) },
                        onTurnOff = { runServerAction(server, SessionMcpAction.OFF) },
                        onTurnOn = { runServerAction(server, SessionMcpAction.ON) },
                        onOpenMarketplace = {
                            onDismissSheet()
                            onNavigate(AppRoute.Marketplace(host.id, MarketTabKind.Installed))
                        },
                    )
                }
            }
        }

        // Live "MCP servers changed" + "Use now" apply banner
        if (changed.isNotEmpty()) {
            SessionMcpUseNowBanner(
                changed = changed,
                idle = idle,
                connected = connected,
                applying = applying,
                onApply = {
                    if (applying || !idle || !connected) return@SessionMcpUseNowBanner
                    scope.launch {
                        applying = true
                        try {
                            sessionModel.applySessionMcp()
                                .onSuccess {
                                    failure = null
                                    host.app?.showToast(KettuStrings.t("MCP servers updated for next turn"))
                                }
                                .onFailure { err ->
                                    failure = KettuStrings.tf(
                                        "Could not use the servers now: %@",
                                        failureWords(err, hostState.name),
                                    )
                                }
                        } finally {
                            applying = false
                        }
                        reloadServers()
                    }
                },
            )
        }

        if (!failure.isNullOrBlank()) {
            HostBanner(text = failure!!)
        }
    }

    // Server detail inspection sheet
    val detailTarget = inspectedServer
    if (detailTarget != null) {
        SessionMcpServerSheet(
            server = detailTarget,
            keptServer = keptById[detailTarget.serverId],
            signsInHere = flowsById[detailTarget.serverId] == "device",
            host = host,
            computerName = hostState.name,
            connected = connected,
            busy = busyServerId == detailTarget.serverId,
            onAct = { action -> runServerAction(detailTarget, action) },
            onReviewChanges = {
                inspectedServer = null
                reviewingServer = detailTarget
            },
            onSignIn = {
                inspectedServer = null
                signingInServer = keptById[detailTarget.serverId]
            },
            onOpenMarketplace = {
                inspectedServer = null
                onDismissSheet()
                onNavigate(AppRoute.Marketplace(host.id, MarketTabKind.Installed))
            },
            onDismiss = { inspectedServer = null },
        )
    }

    // Held tool changes review sheet
    val reviewTarget = reviewingServer
    if (reviewTarget != null) {
        SessionMcpToolReviewSheet(
            host = host,
            serverId = reviewTarget.serverId,
            title = reviewTarget.title,
            initialChanges = reviewTarget.changes,
            onAccepted = {
                scope.launch { reloadServers() }
            },
            onDismiss = { reviewingServer = null },
        )
    }

    // Device-code OAuth sign-in sheet
    val signInTarget = signingInServer
    if (signInTarget != null) {
        SessionMcpSignInSheet(
            host = host,
            server = signInTarget,
            onConnected = {
                scope.launch { reloadServers() }
            },
            onDismiss = { signingInServer = null },
        )
    }
}

@Composable
private fun SessionMcpUseNowBanner(
    changed: List<String>,
    idle: Boolean,
    connected: Boolean,
    applying: Boolean,
    onApply: () -> Unit,
) {
    val colors = Palette.colors
    val namesText = remember(changed, KettuStrings.currentLocale) {
        formatChangedServerList(changed, KettuStrings.isChinese())
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(colors.primaryBg)
            .padding(start = 12.dp, end = 9.dp, top = 9.dp, bottom = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        KettuIconView(icon = KettuIcon.Info, size = 16.dp, tint = colors.primaryInk)
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = KettuStrings.t("MCP servers changed"),
                style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                color = colors.primaryInk,
            )
            val changedSentence = if (changed.size == 1) {
                KettuStrings.tf("%@ was added or changed since this session started.", namesText)
            } else {
                KettuStrings.tf("%@ were added or changed since this session started.", namesText)
            }
            Text(
                text = changedSentence,
                style = KettuType.facts.copy(fontSize = 12.5.sp),
                color = colors.primaryInk.copy(alpha = 0.88f),
                softWrap = true,
            )
            if (!idle) {
                Text(
                    text = KettuStrings.t("Available once the turn ends"),
                    style = KettuType.tag,
                    color = colors.primaryInk.copy(alpha = 0.78f),
                )
            }
        }
        val canTap = !applying && idle && connected
        Surface(
            modifier = Modifier
                .heightIn(min = 32.dp)
                .clip(RoundedCornerShape(8.dp))
                .clickable(enabled = canTap, onClick = onApply),
            shape = RoundedCornerShape(8.dp),
            color = colors.card.copy(alpha = if (canTap) 0.92f else 0.55f),
            border = BorderStroke(0.5.dp, colors.primaryInk.copy(alpha = 0.22f)),
        ) {
            Box(
                modifier = Modifier.padding(horizontal = 11.dp, vertical = 6.dp),
                contentAlignment = Alignment.Center,
            ) {
                if (applying) {
                    DotMatrix(size = 12.dp, color = colors.primaryInk, animated = true)
                } else {
                    Text(
                        text = KettuStrings.t("Use now"),
                        style = KettuType.buttonSmall,
                        color = colors.primaryInk.copy(alpha = if (canTap) 1f else 0.5f),
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

@Composable
private fun SessionMcpRow(
    server: SessionMcpServer,
    computerName: String,
    signsInHere: Boolean,
    first: Boolean,
    connected: Boolean,
    busy: Boolean,
    onOpenDetail: () -> Unit,
    onReview: () -> Unit,
    onSignIn: () -> Unit,
    onReconnect: () -> Unit,
    onTurnOff: () -> Unit,
    onTurnOn: () -> Unit,
    onOpenMarketplace: () -> Unit,
) {
    val colors = Palette.colors
    var menuOpen by remember(server.serverId) { mutableStateOf(false) }

    Column(modifier = Modifier.fillMaxWidth()) {
        if (!first) {
            HorizontalDivider(color = colors.line, thickness = 0.5.dp)
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 50.dp)
                .clip(RoundedCornerShape(10.dp))
                .clickable(onClick = onOpenDetail)
                .padding(vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .alpha(if (server.off) 0.45f else 1f),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                SessionMcpServerTile(server = server, size = 24.dp)
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = server.name,
                            style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        if (server.project) {
                            Box(
                                modifier = Modifier
                                    .border(0.5.dp, colors.lineStrong, RoundedCornerShape(5.dp))
                                    .padding(horizontal = 5.dp, vertical = 1.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("This project’s"),
                                    style = KettuType.tag.copy(fontSize = 10.5.sp, fontWeight = FontWeight.Medium),
                                    color = colors.ink3,
                                    maxLines = 1,
                                )
                            }
                        }
                    }

                    SessionMcpFactsLine(
                        server = server,
                        computerName = computerName,
                        signsInHere = signsInHere,
                    )
                }
            }

            if (busy) {
                Box(
                    modifier = Modifier.size(32.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    DotMatrix(size = 12.dp, color = colors.control, animated = true)
                }
            } else if (server.off) {
                KettuButton(
                    text = KettuStrings.t("Turn on"),
                    onClick = onTurnOn,
                    style = KettuButtonStyle.Subtle,
                    enabled = connected && server.routed,
                    compact = true,
                )
            } else if (server.heldChanges != null) {
                KettuButton(
                    text = KettuStrings.t("Review"),
                    onClick = onReview,
                    style = KettuButtonStyle.Subtle,
                    enabled = connected,
                    compact = true,
                )
            } else if (server.state is SessionMcpRunState.NeedsSignIn && signsInHere && !server.project) {
                KettuButton(
                    text = KettuStrings.t("Sign in"),
                    onClick = onSignIn,
                    style = KettuButtonStyle.Subtle,
                    enabled = connected,
                    compact = true,
                )
            } else {
                val moreDesc = KettuStrings.tf("More for %@", server.name)
                Box {
                    Box(
                        modifier = Modifier
                            .size(32.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .semantics { contentDescription = moreDesc }
                            .clickable(enabled = connected) { menuOpen = true },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(
                            icon = KettuIcon.More,
                            size = 18.dp,
                            tint = if (connected) colors.ink3 else colors.disabled,
                        )
                    }
                    DropdownMenu(
                        expanded = menuOpen,
                        onDismissRequest = { menuOpen = false },
                    ) {
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Reconnect"), color = if (server.routed) colors.ink else colors.disabled) },
                            leadingIcon = {
                                KettuIconView(
                                    icon = KettuIcon.Refresh,
                                    size = 16.dp,
                                    tint = if (server.routed) colors.ink2 else colors.disabled,
                                )
                            },
                            enabled = server.routed,
                            onClick = {
                                menuOpen = false
                                onReconnect()
                            },
                        )
                        DropdownMenuItem(
                            text = {
                                Text(
                                    KettuStrings.t("Turn off for this session"),
                                    color = if (server.routed) colors.ink else colors.disabled,
                                )
                            },
                            leadingIcon = {
                                KettuIconView(
                                    icon = KettuIcon.Power,
                                    size = 16.dp,
                                    tint = if (server.routed) colors.ink2 else colors.disabled,
                                )
                            },
                            enabled = server.routed,
                            onClick = {
                                menuOpen = false
                                onTurnOff()
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Server details"), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Info, size = 16.dp, tint = colors.ink2) },
                            onClick = {
                                menuOpen = false
                                onOpenDetail()
                            },
                        )
                        if (!server.project) {
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("Open server page"), color = colors.ink) },
                                leadingIcon = { KettuIconView(icon = KettuIcon.External, size = 16.dp, tint = colors.ink2) },
                                onClick = {
                                    menuOpen = false
                                    onOpenMarketplace()
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SessionMcpFactsLine(
    server: SessionMcpServer,
    computerName: String,
    signsInHere: Boolean,
) {
    val colors = Palette.colors
    if (server.off) {
        Text(
            text = KettuStrings.t("Off for this session"),
            style = KettuType.facts.copy(fontSize = 12.5.sp),
            color = colors.ink3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        return
    }
    val held = server.heldChanges
    if (held != null) {
        Box(
            modifier = Modifier
                .clip(RoundedCornerShape(6.dp))
                .background(colors.warningTint)
                .padding(horizontal = 7.dp, vertical = 2.dp),
        ) {
            Text(
                text = KettuStrings.tf("%lld tools changed, held back", held.count),
                style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                color = colors.warning,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        return
    }

    val stateVisual = sessionMcpStateVisual(server.state)
    val tail = formatSessionMcpFactsTail(server, computerName, signsInHere)

    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (stateVisual != null) {
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(stateVisual.dot),
            )
            Text(
                text = stateVisual.label,
                style = KettuType.facts.copy(fontSize = 12.5.sp),
                color = stateVisual.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (tail.isNotEmpty()) {
            Text(
                text = tail,
                style = KettuType.facts.copy(fontSize = 12.5.sp),
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false),
            )
        }
    }
}

private data class SessionMcpStateVisual(
    val label: String,
    val ink: Color,
    val dot: Color,
)

@Composable
private fun sessionMcpStateVisual(state: SessionMcpRunState): SessionMcpStateVisual? {
    val colors = Palette.colors
    return when (state) {
        is SessionMcpRunState.Running -> SessionMcpStateVisual(
            label = KettuStrings.t("Connected"),
            ink = colors.success,
            dot = colors.ok,
        )
        SessionMcpRunState.Idle -> SessionMcpStateVisual(
            label = KettuStrings.t("Idle"),
            ink = colors.ink3,
            dot = colors.faint,
        )
        SessionMcpRunState.Starting -> SessionMcpStateVisual(
            label = KettuStrings.t("Starting…"),
            ink = colors.primaryInk,
            dot = colors.control,
        )
        SessionMcpRunState.NeedsSignIn -> SessionMcpStateVisual(
            label = KettuStrings.t("Needs sign-in"),
            ink = colors.warning,
            dot = colors.limitWarn,
        )
        SessionMcpRunState.ByAgent -> SessionMcpStateVisual(
            label = KettuStrings.t("Run by the agent"),
            ink = colors.ink3,
            dot = colors.faint,
        )
        is SessionMcpRunState.Error -> SessionMcpStateVisual(
            label = state.reason.ifBlank { KettuStrings.t("Failed") },
            ink = colors.danger,
            dot = colors.limitBad,
        )
        SessionMcpRunState.Other -> null
    }
}

/** Server icon tile: site favicon when remote URL is present, else deterministic hue MCP tile. */
@Composable
internal fun SessionMcpServerTile(
    server: SessionMcpServer,
    size: Dp = 24.dp,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val hueAccent = remember(server.serverId, colors.isDark) {
        val accents = listOf(
            colors.projectIconBlue,
            colors.projectIconPurple,
            colors.projectIconGreen,
            colors.projectIconOrange,
            colors.projectIconPink,
            colors.projectIconSlate,
        )
        accents[abs(server.serverId.hashCode()) % accents.size]
    }
    val shape = RoundedCornerShape(size * 0.28f)

    Box(
        modifier = modifier
            .size(size)
            .clip(shape)
            .background(hueAccent.copy(alpha = if (colors.isDark) 0.20f else 0.12f))
            .border(0.5.dp, hueAccent.copy(alpha = 0.25f), shape),
        contentAlignment = Alignment.Center,
    ) {
        if (!server.site.isNullOrBlank()) {
            SiteIconBadge(
                url = server.site,
                size = size * 0.72f,
                cornerRadius = size * 0.18f,
                fallbackIcon = KettuIcon.Mcp,
                fallbackTint = hueAccent,
            )
        } else {
            KettuIconView(
                icon = KettuIcon.Mcp,
                size = size * 0.62f,
                tint = hueAccent,
            )
        }
    }
}

// ============================================================================
// SessionMcpServerSheet: tapped server inspection sheet (tools, tokens, actions)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun SessionMcpServerSheet(
    server: SessionMcpServer,
    keptServer: MarketServer?,
    signsInHere: Boolean,
    host: HostModel,
    computerName: String,
    connected: Boolean,
    busy: Boolean,
    onAct: (SessionMcpAction) -> Unit,
    onReviewChanges: () -> Unit,
    onSignIn: () -> Unit,
    onOpenMarketplace: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var insight by remember(server.serverId) { mutableStateOf<SessionMcpServerInsight?>(null) }
    var loadingInsight by remember(server.serverId) { mutableStateOf(true) }

    LaunchedEffect(server.serverId, connected) {
        if (!connected) {
            loadingInsight = false
            return@LaunchedEffect
        }
        loadingInsight = true
        runCatching { host.client.sessionMcpInsight(server.serverId) }
            .onSuccess { list ->
                insight = list.firstOrNull { it.serverId == server.serverId } ?: list.firstOrNull()
            }
            .onFailure { err ->
                if (err is CancellationException) throw err
            }
        loadingInsight = false
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.card,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // Header
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(11.dp),
            ) {
                SessionMcpServerTile(server = server, size = 34.dp)
                Column(modifier = Modifier.weight(1f)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = server.title.ifBlank { server.name },
                            style = KettuType.navTitle,
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        if (server.project) {
                            Box(
                                modifier = Modifier
                                    .border(0.5.dp, colors.lineStrong, RoundedCornerShape(5.dp))
                                    .padding(horizontal = 5.dp, vertical = 1.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("This project’s"),
                                    style = KettuType.tag.copy(fontSize = 10.5.sp, fontWeight = FontWeight.Medium),
                                    color = colors.ink3,
                                )
                            }
                        }
                    }
                    if (server.title != server.name) {
                        Text(
                            text = server.name,
                            style = KettuType.code.copy(fontSize = 12.5.sp),
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                Box(
                    modifier = Modifier
                        .size(30.dp)
                        .clip(CircleShape)
                        .background(colors.subtle)
                        .clickable(onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 15.dp, tint = colors.ink2)
                }
            }

            // Status & transport facts card
            Surface(
                shape = RoundedCornerShape(14.dp),
                color = colors.subtle,
                border = BorderStroke(0.5.dp, colors.line),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 13.dp, vertical = 4.dp),
                ) {
                    val stateVisual = sessionMcpStateVisual(server.state)
                    ServerDetailRow(label = KettuStrings.t("Status"), first = true) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            if (server.off) {
                                Text(
                                    text = KettuStrings.t("Off for this session"),
                                    style = KettuType.facts.copy(fontSize = 13.5.sp),
                                    color = colors.ink3,
                                )
                            } else if (stateVisual != null) {
                                Box(
                                    modifier = Modifier
                                        .size(7.dp)
                                        .clip(CircleShape)
                                        .background(stateVisual.dot),
                                )
                                Text(
                                    text = stateVisual.label,
                                    style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                                    color = stateVisual.ink,
                                )
                            }
                        }
                    }

                    val sourceTarget = server.site ?: keptServer?.spec?.runs?.takeIf { it.isNotBlank() }
                    if (sourceTarget != null) {
                        val sourceLabel = if (server.site != null || keptServer?.spec?.isRemote == true) {
                            KettuStrings.t("Address")
                        } else {
                            KettuStrings.t("Command")
                        }
                        ServerDetailRow(label = sourceLabel) {
                            SelectionContainer {
                                Text(
                                    text = sourceTarget,
                                    style = KettuType.code.copy(fontSize = 12.5.sp),
                                    color = colors.ink,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }

                    val transportLabel = when {
                        !server.routed -> KettuStrings.t("Run by the agent")
                        keptServer?.spec?.transport == "sse" -> KettuStrings.t("Remote, over SSE")
                        server.site != null || keptServer?.spec?.isRemote == true -> KettuStrings.t("Remote, over HTTP")
                        else -> KettuStrings.t("Local command")
                    }
                    ServerDetailRow(label = KettuStrings.t("Transport")) {
                        Text(
                            text = transportLabel,
                            style = KettuType.facts.copy(fontSize = 13.5.sp),
                            color = colors.ink,
                        )
                    }

                    if (server.tools != null || server.tokens != null) {
                        ServerDetailRow(label = KettuStrings.t("Context")) {
                            val parts = buildList {
                                server.tools?.let { add(KettuStrings.tf("%lld tools", it)) }
                                server.tokens?.let { add(KettuStrings.tf("~%@ tokens / turn", formatSessionMcpTokens(it))) }
                            }.joinToString(" · ")
                            Text(
                                text = parts,
                                style = KettuType.facts.copy(fontSize = 13.5.sp),
                                color = colors.ink,
                            )
                        }
                    }
                }
            }

            // Held tool changes callout
            val held = server.changes?.takeIf { it.count > 0 }
            if (held != null) {
                Surface(
                    shape = RoundedCornerShape(12.dp),
                    color = colors.warningTint,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Alert, size = 16.dp, tint = colors.warning)
                        Text(
                            text = if (held.holds) {
                                KettuStrings.tf("%lld tools changed, held back", held.count)
                            } else {
                                KettuStrings.tf("%lld tools changed", held.count)
                            },
                            style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                            color = colors.warning,
                            modifier = Modifier.weight(1f),
                        )
                        KettuButton(
                            text = KettuStrings.t("Review"),
                            onClick = onReviewChanges,
                            style = KettuButtonStyle.Primary,
                            enabled = connected,
                            compact = true,
                        )
                    }
                }
            }

            // OAuth sign-in callout
            if (server.state is SessionMcpRunState.NeedsSignIn && !server.project) {
                Surface(
                    shape = RoundedCornerShape(12.dp),
                    color = colors.warningTint,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Key, size = 16.dp, tint = colors.warning)
                        Text(
                            text = if (signsInHere) {
                                KettuStrings.t("Needs sign-in")
                            } else {
                                KettuStrings.tf("Sign in on %@", computerName)
                            },
                            style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                            color = colors.warning,
                            modifier = Modifier.weight(1f),
                        )
                        if (signsInHere && keptServer != null) {
                            KettuButton(
                                text = KettuStrings.t("Sign in"),
                                onClick = onSignIn,
                                style = KettuButtonStyle.Primary,
                                enabled = connected,
                                compact = true,
                            )
                        }
                    }
                }
            }

            // Quick session controls
            if (server.routed || !server.project) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (busy) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 40.dp)
                                .clip(RoundedCornerShape(10.dp))
                                .background(colors.subtle),
                            contentAlignment = Alignment.Center,
                        ) {
                            DotMatrix(size = 14.dp, color = colors.control, animated = true)
                        }
                    } else {
                        if (server.routed) {
                            if (server.off) {
                                KettuButton(
                                    text = KettuStrings.t("Turn on"),
                                    icon = KettuIcon.Power,
                                    onClick = { onAct(SessionMcpAction.ON) },
                                    style = KettuButtonStyle.Primary,
                                    enabled = connected,
                                    compact = true,
                                    modifier = Modifier.weight(1f),
                                )
                            } else {
                                KettuButton(
                                    text = KettuStrings.t("Reconnect"),
                                    icon = KettuIcon.Refresh,
                                    onClick = { onAct(SessionMcpAction.RECONNECT) },
                                    style = KettuButtonStyle.Subtle,
                                    enabled = connected,
                                    compact = true,
                                    modifier = Modifier.weight(1f),
                                )
                                KettuButton(
                                    text = KettuStrings.t("Turn off"),
                                    icon = KettuIcon.Power,
                                    onClick = { onAct(SessionMcpAction.OFF) },
                                    style = KettuButtonStyle.Subtle,
                                    enabled = connected,
                                    compact = true,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                        }
                        if (!server.project) {
                            KettuButton(
                                text = KettuStrings.t("Manage"),
                                icon = KettuIcon.External,
                                onClick = onOpenMarketplace,
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                }
            }

            // Tools & token breakdown
            val tools = insight?.tools
            val agents = insight?.agents.orEmpty()
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = KettuStrings.t("Tools"),
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                        modifier = Modifier.weight(1f),
                    )
                    val shownCount = tools?.size ?: server.tools
                    if (shownCount != null) {
                        Text(
                            text = shownCount.toString(),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }

                if (agents.isNotEmpty()) {
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        agents.forEach { cost ->
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(7.dp))
                                    .background(colors.subtle)
                                    .padding(horizontal = 8.dp, vertical = 4.dp),
                            ) {
                                Text(
                                    text = "${cost.agentId} · ~${formatSessionMcpTokens(cost.tokens)}",
                                    style = KettuType.tag,
                                    color = colors.ink2,
                                )
                            }
                        }
                    }
                }

                if (loadingInsight) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 18.dp),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                        Spacer(Modifier.width(8.dp))
                        Text(
                            text = KettuStrings.t("Loading tools…"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                } else if (tools.isNullOrEmpty()) {
                    Text(
                        text = KettuStrings.t("Its tools show here once a session or a check has listed them."),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(vertical = 8.dp),
                    )
                } else {
                    Surface(
                        shape = RoundedCornerShape(14.dp),
                        color = colors.subtle,
                        border = BorderStroke(0.5.dp, colors.line),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(modifier = Modifier.fillMaxWidth()) {
                            tools.forEachIndexed { idx, tool ->
                                if (idx > 0) {
                                    HorizontalDivider(color = colors.line, thickness = 0.5.dp)
                                }
                                SessionMcpToolInfoRow(tool = tool)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ServerDetailRow(
    label: String,
    first: Boolean = false,
    value: @Composable () -> Unit,
) {
    val colors = Palette.colors
    if (!first) {
        HorizontalDivider(color = colors.line, thickness = 0.5.dp)
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            text = label,
            style = KettuType.facts.copy(fontSize = 13.sp),
            color = colors.ink3,
            modifier = Modifier.width(82.dp),
        )
        Box(modifier = Modifier.weight(1f)) {
            value()
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SessionMcpToolInfoRow(tool: SessionMcpToolInfo) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (tool.off) 0.5f else 1f)
            .padding(horizontal = 12.dp, vertical = 9.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(
                text = tool.name,
                style = KettuType.code.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (tool.bytes > 0) {
                val approxTokens = (tool.bytes / 4).coerceAtLeast(1)
                Text(
                    text = "~$approxTokens",
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
        }
        if (tool.tags.isNotEmpty() || tool.isHeld || tool.off) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(5.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                if (tool.isHeld) {
                    McpSemanticPill(
                        text = KettuStrings.t("Held"),
                        ink = colors.warning,
                        bg = colors.warningTint,
                    )
                }
                if (tool.off) {
                    McpSemanticPill(
                        text = KettuStrings.t("Off"),
                        ink = colors.ink3,
                        bg = colors.card,
                    )
                }
                tool.tags.forEach { tag -> McpToolTagPill(tag = tag) }
            }
        }
        if (tool.summary.isNotBlank()) {
            Text(
                text = tool.summary,
                style = KettuType.facts.copy(fontSize = 12.5.sp),
                color = colors.ink2,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

// ============================================================================
// SessionMcpToolReviewSheet: held tool-change diff review (1:1 McpToolReview.swift)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SessionMcpToolReviewSheet(
    host: HostModel,
    serverId: String,
    title: String,
    initialChanges: SessionMcpToolChanges?,
    onAccepted: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    var diffs by remember(serverId) { mutableStateOf<List<SessionMcpToolDiff>?>(null) }
    var readError by remember(serverId) { mutableStateOf<String?>(null) }
    var checked by remember(serverId) { mutableStateOf<Set<String>>(emptySet()) }
    var accepting by remember(serverId) { mutableStateOf(false) }
    var acceptError by remember(serverId) { mutableStateOf<String?>(null) }
    var guardKind by remember(serverId) { mutableStateOf(initialChanges?.guardKind) }
    var since by remember(serverId) { mutableStateOf(initialChanges?.since) }
    var tagsByTool by remember(serverId) { mutableStateOf<Map<String, List<String>>>(emptyMap()) }

    val waiting = remember(diffs) { diffs.orEmpty().filter { it.kind != SessionMcpToolDiff.Kind.REMOVED } }
    val removed = remember(diffs) { diffs.orEmpty().filter { it.kind == SessionMcpToolDiff.Kind.REMOVED } }
    val holds = (guardKind ?: initialChanges?.guardKind) != SessionMcpToolChanges.Guard.NOTE

    suspend fun loadDiffs() {
        try {
            val found = host.client.sessionMcpToolDiff(serverId)
            val insight = runCatching { host.client.sessionMcpInsight(serverId) }.getOrNull()
                ?.firstOrNull { it.serverId == serverId }
            if (insight != null) {
                tagsByTool = insight.tools.orEmpty().associate { it.name to it.tags }
            }
            diffs = found
            readError = null
            // Nothing starts checked: the user inspects each change before accepting.
            checked = emptySet()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            readError = failureWords(e, hostState.name)
        }
    }

    LaunchedEffect(serverId) {
        loadDiffs()
    }

    LaunchedEffect(serverId, host.id) {
        host.channel.events.collect { ev ->
            val change = SessionMcpToolsChange.fromEvent(ev.payload) ?: return@collect
            if (change.serverId != serverId) return@collect
            guardKind = change.changes?.guardKind
            since = change.changes?.since
            loadDiffs()
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.desk,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding(),
        ) {
            // Scrollable body
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .heightIn(max = 540.dp)
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp)
                    .padding(top = 6.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                // Header
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(
                        text = KettuStrings.tf("Tool changes in %@", title),
                        style = KettuType.navTitle.copy(fontSize = 18.sp),
                        color = colors.ink,
                    )
                    Text(
                        text = if (holds) {
                            KettuStrings.t("Agents get the tools you check once you accept them; the rest stay held back.")
                        } else {
                            KettuStrings.t("Accepting a change stops the notice; agents have these tools either way.")
                        },
                        style = KettuType.facts.copy(fontSize = 13.5.sp),
                        color = colors.ink2,
                        softWrap = true,
                    )
                }

                when {
                    readError != null -> {
                        HostBanner(text = KettuStrings.tf("Could not read the changes: %@", readError!!))
                    }
                    diffs == null -> {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 32.dp),
                            horizontalArrangement = Arrangement.Center,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                            Spacer(Modifier.width(8.dp))
                            Text(
                                text = KettuStrings.t("Reading the changes…"),
                                style = KettuType.facts.copy(fontSize = 14.sp),
                                color = colors.ink3,
                            )
                        }
                    }
                    (waiting.isEmpty() && removed.isEmpty()) || (waiting.isEmpty() && !holds) -> {
                        Text(
                            text = KettuStrings.t("Nothing waits to be accepted any more."),
                            style = KettuType.facts.copy(fontSize = 14.sp),
                            color = colors.ink3,
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 32.dp),
                        )
                    }
                    else -> {
                        val ordered = waiting + removed
                        Surface(
                            shape = RoundedCornerShape(14.dp),
                            color = colors.card,
                            border = BorderStroke(0.5.dp, colors.line),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Column(modifier = Modifier.fillMaxWidth()) {
                                ordered.forEachIndexed { idx, diff ->
                                    ToolDiffReviewItem(
                                        diff = diff,
                                        checked = if (diff.kind == SessionMcpToolDiff.Kind.REMOVED) {
                                            null
                                        } else {
                                            diff.name in checked
                                        },
                                        first = idx == 0,
                                        tags = tagsByTool[diff.name].orEmpty(),
                                        onToggle = { on ->
                                            checked = if (on) checked + diff.name else checked - diff.name
                                        },
                                    )
                                }
                            }
                        }

                        val footnote = formatToolReviewFootnote(
                            sinceMs = since ?: initialChanges?.since,
                            holds = holds,
                            title = title,
                        )
                        if (footnote.isNotBlank()) {
                            Text(
                                text = footnote,
                                style = KettuType.facts.copy(fontSize = 12.5.sp),
                                color = colors.ink3,
                                modifier = Modifier.padding(horizontal = 8.dp),
                            )
                        }

                        if (!acceptError.isNullOrBlank()) {
                            HostBanner(text = acceptError!!)
                        }
                    }
                }
            }

            // Sticky bottom action bar
            HorizontalDivider(color = colors.line, thickness = 0.5.dp)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.card)
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                KettuButton(
                    text = KettuStrings.t("Keep all held"),
                    onClick = onDismiss,
                    style = KettuButtonStyle.Subtle,
                    modifier = Modifier.weight(0.44f),
                )
                val canAccept = checked.isNotEmpty() && !accepting && host.isOnline
                if (accepting) {
                    Box(
                        modifier = Modifier
                            .weight(0.56f)
                            .heightIn(min = 44.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.primaryBg),
                        contentAlignment = Alignment.Center,
                    ) {
                        DotMatrix(size = 14.dp, color = colors.primaryInk, animated = true)
                    }
                } else {
                    KettuButton(
                        text = KettuStrings.tf("Accept %lld", checked.size),
                        icon = KettuIcon.Check,
                        onClick = {
                            if (!canAccept) return@KettuButton
                            scope.launch {
                                accepting = true
                                acceptError = null
                                try {
                                    host.client.acceptSessionMcpTools(serverId, checked.sorted())
                                    onAccepted()
                                    onDismiss()
                                } catch (e: CancellationException) {
                                    throw e
                                } catch (e: Throwable) {
                                    acceptError = KettuStrings.tf(
                                        "Could not accept the changes: %@",
                                        failureWords(e, hostState.name),
                                    )
                                } finally {
                                    accepting = false
                                }
                            }
                        },
                        style = KettuButtonStyle.Primary,
                        enabled = canAccept,
                        modifier = Modifier.weight(0.56f),
                    )
                }
            }
        }
    }
}

private fun formatToolReviewFootnote(sinceMs: Double?, holds: Boolean, title: String): String {
    val date = sinceMs?.takeIf { it > 0.0 }?.let { ms ->
        val locale = if (KettuStrings.isChinese()) Locale.SIMPLIFIED_CHINESE else Locale.US
        DateFormat.getDateInstance(DateFormat.MEDIUM, locale).format(Date(ms.toLong()))
    }
    return if (holds) {
        if (date != null) {
            KettuStrings.tf("Changed on %@. Tools you don't accept stay held back; the rest of %@ keeps working.", date, title)
        } else {
            KettuStrings.tf("Tools you don't accept stay held back; the rest of %@ keeps working.", title)
        }
    } else {
        date?.let { KettuStrings.tf("Changed on %@.", it) } ?: ""
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ToolDiffReviewItem(
    diff: SessionMcpToolDiff,
    checked: Boolean?,
    first: Boolean,
    tags: List<String>,
    onToggle: (Boolean) -> Unit,
) {
    val colors = Palette.colors
    Column(modifier = Modifier.fillMaxWidth()) {
        if (!first) {
            HorizontalDivider(
                color = colors.line,
                thickness = 0.5.dp,
                modifier = Modifier.padding(start = 46.dp),
            )
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .then(
                    if (checked != null) {
                        Modifier.clickable { onToggle(!checked) }
                    } else {
                        Modifier
                    },
                )
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (checked != null) {
                ToolReviewCheckbox(on = checked, modifier = Modifier.padding(top = 1.dp))
            } else {
                Spacer(Modifier.size(20.dp))
            }
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = diff.name,
                    style = KettuType.code.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    val (tagLabel, tagInk, tagBg) = when (diff.kind) {
                        SessionMcpToolDiff.Kind.ADDED -> Triple(KettuStrings.t("New (added)"), colors.primaryInk, colors.primaryBg)
                        SessionMcpToolDiff.Kind.CHANGED -> Triple(KettuStrings.t("Changed"), colors.warning, colors.warningTint)
                        SessionMcpToolDiff.Kind.REMOVED -> Triple(KettuStrings.t("Removed"), colors.ink2, colors.subtle)
                    }
                    McpSemanticPill(text = tagLabel, ink = tagInk, bg = tagBg)
                    tags.forEach { tag -> McpToolTagPill(tag = tag) }
                }

                if (diff.kind == SessionMcpToolDiff.Kind.REMOVED) {
                    Text(
                        text = KettuStrings.t("Gone from the server; nothing to accept."),
                        style = KettuType.facts.copy(fontSize = 13.sp),
                        color = colors.ink3,
                    )
                } else {
                    val descLines = diff.descriptionLines
                    val paramLines = diff.parameterLines
                    if (descLines.isNotEmpty() || paramLines.isNotEmpty()) {
                        Surface(
                            shape = RoundedCornerShape(11.dp),
                            color = colors.card,
                            border = BorderStroke(0.5.dp, colors.line),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(bottom = 5.dp),
                            ) {
                                if (descLines.isNotEmpty()) {
                                    Text(
                                        text = KettuStrings.t("Description").uppercase(Locale.ROOT),
                                        style = KettuType.tag.copy(fontSize = 10.5.sp, fontWeight = FontWeight.Medium),
                                        color = colors.faint,
                                        modifier = Modifier.padding(horizontal = 10.dp, vertical = 5.dp),
                                    )
                                    descLines.forEach { line ->
                                        ToolDiffLineRow(line = line, mono = false)
                                    }
                                }
                                if (paramLines.isNotEmpty()) {
                                    Text(
                                        text = KettuStrings.t("Parameters").uppercase(Locale.ROOT),
                                        style = KettuType.tag.copy(fontSize = 10.5.sp, fontWeight = FontWeight.Medium),
                                        color = colors.faint,
                                        modifier = Modifier.padding(
                                            start = 10.dp,
                                            end = 10.dp,
                                            top = if (descLines.isEmpty()) 5.dp else 8.dp,
                                            bottom = 4.dp,
                                        ),
                                    )
                                    paramLines.forEach { line ->
                                        ToolDiffLineRow(line = line, mono = true)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ToolReviewCheckbox(
    on: Boolean,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(6.dp)
    Box(
        modifier = modifier
            .size(20.dp)
            .clip(shape)
            .then(
                if (on) {
                    Modifier.background(colors.control)
                } else {
                    Modifier.border(1.5.dp, colors.lineStrong, shape)
                },
            ),
        contentAlignment = Alignment.Center,
    ) {
        if (on) {
            KettuIconView(icon = KettuIcon.Check, size = 13.dp, tint = Color.White)
        }
    }
}

@Composable
private fun ToolDiffLineRow(
    line: SessionMcpToolDiff.Line,
    mono: Boolean,
) {
    val colors = Palette.colors
    val accent = if (line.added) colors.ghOpen else colors.ghClosed
    val bg = if (line.added) colors.diffAdd else colors.diffDel

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(bg),
        verticalAlignment = Alignment.Top,
    ) {
        Box(
            modifier = Modifier
                .width(2.5.dp)
                .height(22.dp)
                .background(accent),
        )
        Row(
            modifier = Modifier
                .weight(1f)
                .padding(horizontal = 8.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(7.dp),
            verticalAlignment = Alignment.Top,
        ) {
            Text(
                text = if (line.added) "+" else "-",
                style = KettuType.code.copy(fontSize = 12.sp, fontWeight = FontWeight.SemiBold),
                color = accent,
            )
            Text(
                text = line.text,
                style = (if (mono) KettuType.code.copy(fontSize = 12.5.sp) else KettuType.facts.copy(fontSize = 13.sp)).copy(
                    textDecoration = if (line.added) TextDecoration.None else TextDecoration.LineThrough,
                ),
                color = if (line.added) colors.ink else colors.ink2,
                softWrap = true,
                modifier = Modifier.weight(1f),
            )
        }
    }
}

@Composable
private fun McpToolTagPill(tag: String) {
    val colors = Palette.colors
    val isDelete = tag == "deletes"
    val label = when (tag) {
        "read-only" -> KettuStrings.t("Read-only")
        "deletes" -> KettuStrings.t("Deletes")
        else -> KettuStrings.t("Changes things")
    }
    McpSemanticPill(
        text = label,
        ink = if (isDelete) colors.danger else colors.ink2,
        bg = if (isDelete) colors.dangerTint else colors.subtle,
    )
}

@Composable
private fun McpSemanticPill(
    text: String,
    ink: Color,
    bg: Color,
) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(5.dp))
            .background(bg)
            .padding(horizontal = 6.dp, vertical = 2.dp),
    ) {
        Text(
            text = text,
            style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.Medium),
            color = ink,
            maxLines = 1,
        )
    }
}

// ============================================================================
// SessionMcpSignInSheet: device-code OAuth sign-in directly from Session info
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SessionMcpSignInSheet(
    host: HostModel,
    server: MarketServer,
    onConnected: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    val isBrowserFlow = server.spec.oauthFlow == "browser"
    val serverTitle = server.title.ifBlank { server.name }
    val initialDomain = remember(server.id, server.spec.url) {
        extractOAuthDisplayDomain(serverUrl = server.spec.url, fallback = serverTitle)
    }

    var connectStart by remember(server.id) { mutableStateOf<ConnectStart?>(null) }
    var starting by remember(server.id) { mutableStateOf(!isBrowserFlow) }
    var reopenBusy by remember(server.id) { mutableStateOf(false) }
    var hostOpenDegraded by remember(server.id) { mutableStateOf(false) }
    var error by remember(server.id) { mutableStateOf<String?>(null) }

    val pendingLogin = rememberPendingMcpLoginHandle(
        host = host,
        loginId = pendingLoginIdFor(connectStart),
    )
    val latestPendingLogin by rememberUpdatedState(pendingLogin)

    fun cancelAndDismiss() {
        pendingLogin?.cancelIfPending()
        onDismiss()
    }

    fun beginConnect() {
        scope.launch {
            starting = true
            error = null
            hostOpenDegraded = false
            try {
                val started = host.client.marketConnect(server.id, openOnHost = true)
                connectStart = started
                if (started is ConnectStart.Open) {
                    onConnected()
                    onDismiss()
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                error = failureWords(e, hostState.name)
            } finally {
                starting = false
            }
        }
    }

    // 设备码 OAuth 打开即自动拉起；浏览器 OAuth 等待用户明确点击“在 <电脑> 上继续”再打开主机浏览器
    LaunchedEffect(server.id, isBrowserFlow) {
        if (!isBrowserFlow) {
            beginConnect()
        }
    }

    LaunchedEffect(server.id, host.id) {
        host.channel.events.collect { ev ->
            val obj = ev.payload as? JsonObject ?: return@collect
            val change = MarketConnectionChange.fromEvent(obj) ?: return@collect
            if (change.serverId != server.id) return@collect
            when (val conn = change.connection) {
                is MarketConnection.Connected -> {
                    latestPendingLogin?.markCompleted()
                    onConnected()
                    onDismiss()
                }
                is MarketConnection.Error -> {
                    error = conn.message.ifBlank { change.error ?: KettuStrings.t("Could not start sign-in") }
                }
                else -> Unit
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = ::cancelAndDismiss,
        sheetState = sheetState,
        containerColor = colors.card,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 20.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = server.title.ifBlank { server.name },
                style = KettuType.navTitle,
                color = colors.ink,
            )
            when {
                starting -> {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 20.dp),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        DotMatrix(size = 15.dp, color = colors.fox, animated = true)
                        Spacer(Modifier.width(8.dp))
                        Text(KettuStrings.t("Starting…"), style = KettuType.facts, color = colors.ink3)
                    }
                }
                error != null && connectStart == null -> {
                    HostBanner(text = error!!)
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuButton(
                            text = KettuStrings.t("Cancel"),
                            style = KettuButtonStyle.Subtle,
                            onClick = ::cancelAndDismiss,
                        )
                        KettuButton(
                            text = if (isBrowserFlow) {
                                KettuStrings.tf("Continue on %@", hostState.name)
                            } else {
                                KettuStrings.t("Retry")
                            },
                            style = KettuButtonStyle.Primary,
                            modifier = Modifier.weight(1f),
                            onClick = { beginConnect() },
                        )
                    }
                }
                connectStart == null && isBrowserFlow -> {
                    Text(
                        text = KettuStrings.tf(
                            "%@ signs in through a browser, so you finish on %@: %@ opens there.",
                            serverTitle,
                            hostState.name,
                            initialDomain,
                        ),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuButton(
                            text = KettuStrings.t("Cancel"),
                            style = KettuButtonStyle.Subtle,
                            onClick = ::cancelAndDismiss,
                        )
                        KettuButton(
                            text = KettuStrings.tf("Continue on %@", hostState.name),
                            style = KettuButtonStyle.Primary,
                            modifier = Modifier.weight(1f),
                            onClick = { beginConnect() },
                        )
                    }
                }
                connectStart is ConnectStart.Device -> {
                    val device = connectStart as ConnectStart.Device
                    Text(
                        text = KettuStrings.t("Copy this one-time code, open the verification page, and authorize Kettu."),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                    Surface(
                        shape = RoundedCornerShape(12.dp),
                        color = colors.subtle,
                        border = BorderStroke(0.5.dp, colors.line),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            SelectionContainer(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = device.userCode,
                                    style = KettuType.code.copy(fontSize = 20.sp, fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                )
                            }
                            KettuButton(
                                text = KettuStrings.t("Copy"),
                                icon = KettuIcon.Copy,
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                onClick = {
                                    copySensitiveText(context, "code", device.userCode)
                                    host.app?.showToast(KettuStrings.t("Device code copied"))
                                },
                            )
                        }
                    }
                    KettuButton(
                        text = KettuStrings.t("Open"),
                        icon = KettuIcon.External,
                        style = KettuButtonStyle.Primary,
                        modifier = Modifier.fillMaxWidth(),
                        onClick = {
                            runCatching {
                                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(device.verificationUri)))
                            }
                        },
                    )
                }
                connectStart is ConnectStart.Browser -> {
                    val browser = connectStart as ConnectStart.Browser
                    val displayDomain = remember(browser.url, initialDomain) {
                        extractOAuthDisplayDomain(authUrl = browser.url, fallback = initialDomain)
                    }
                    val openedOnHost = browser.openedOnHost == true && !hostOpenDegraded
                    fun copyAuthUrl(toastMessage: String = KettuStrings.t("Sign-in link copied")) {
                        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                        cm?.setPrimaryClip(ClipData.newPlainText("sign-in-link", browser.url))
                        host.app?.showToast(toastMessage)
                    }

                    Text(
                        text = KettuStrings.tf("Finish on %@", hostState.name),
                        style = KettuType.rowTitle,
                        color = colors.ink,
                    )
                    Text(
                        text = if (openedOnHost) {
                            KettuStrings.tf(
                                "%@ opened on %@. Complete sign-in there — this updates by itself.",
                                displayDomain,
                                hostState.name,
                            )
                        } else {
                            KettuStrings.tf(
                                "Could not open %@ automatically on %@. Copy the sign-in link and open it in a browser on %@ — this updates by itself.",
                                displayDomain,
                                hostState.name,
                                hostState.name,
                            )
                        },
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                    if (!error.isNullOrBlank()) {
                        HostBanner(text = error!!)
                    }
                    if (openedOnHost) {
                        KettuButton(
                            text = KettuStrings.tf("Open %@ again", displayDomain),
                            style = KettuButtonStyle.Primary,
                            enabled = !reopenBusy,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = {
                                reopenBusy = true
                                error = null
                                scope.launch {
                                    when (val outcome = executeMarketOpenConnect(host.client, browser.loginId)) {
                                        ReopenBrowserOutcome.Reopened -> {
                                            host.app?.showToast(
                                                KettuStrings.tf("Opened %@ on %@", displayDomain, hostState.name),
                                            )
                                        }
                                        ReopenBrowserOutcome.FallbackToCopyLink -> {
                                            hostOpenDegraded = true
                                            copyAuthUrl(
                                                KettuStrings.tf(
                                                    "Couldn't open automatically on %@ — sign-in link copied",
                                                    hostState.name,
                                                ),
                                            )
                                        }
                                        ReopenBrowserOutcome.LoginNotFound -> {
                                            val conn = runCatching { host.client.marketConnections()[server.id] }.getOrNull()
                                            if (conn is MarketConnection.Connected) {
                                                latestPendingLogin?.markCompleted()
                                                onConnected()
                                                onDismiss()
                                            } else {
                                                error = KettuStrings.t("This sign-in session has expired. Close and try signing in again.")
                                            }
                                        }
                                        is ReopenBrowserOutcome.Failed -> {
                                            error = outcome.message
                                        }
                                    }
                                    reopenBusy = false
                                }
                            },
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuButton(
                                text = KettuStrings.t("Cancel"),
                                style = KettuButtonStyle.Ghost,
                                onClick = ::cancelAndDismiss,
                            )
                            KettuButton(
                                text = KettuStrings.t("Copy sign-in link"),
                                style = KettuButtonStyle.Subtle,
                                modifier = Modifier.weight(1f),
                                onClick = { copyAuthUrl() },
                            )
                        }
                    } else {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuButton(
                                text = KettuStrings.t("Cancel"),
                                style = KettuButtonStyle.Ghost,
                                onClick = ::cancelAndDismiss,
                            )
                            KettuButton(
                                text = KettuStrings.t("Copy sign-in link"),
                                style = KettuButtonStyle.Primary,
                                modifier = Modifier.weight(1f),
                                onClick = { copyAuthUrl() },
                            )
                        }
                    }
                }
            }
        }
    }
}
