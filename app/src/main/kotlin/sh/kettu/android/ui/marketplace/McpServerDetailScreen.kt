package cn.sparkon.tutti.ui.marketplace

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import sh.kettu.kit.client.acceptMcpTools
import sh.kettu.kit.client.checkMcp
import sh.kettu.kit.client.communityInstalled
import sh.kettu.kit.client.disconnectServer
import sh.kettu.kit.client.editMarketServers
import sh.kettu.kit.client.marketCatalog
import sh.kettu.kit.client.marketConnect
import sh.kettu.kit.client.marketConnections
import sh.kettu.kit.client.marketKeys
import sh.kettu.kit.client.marketplace
import sh.kettu.kit.client.mcpCalls
import sh.kettu.kit.client.mcpChecks
import sh.kettu.kit.client.mcpInsight
import sh.kettu.kit.client.mcpInstances
import sh.kettu.kit.client.mcpLogs
import sh.kettu.kit.client.mcpTerminal
import sh.kettu.kit.client.mcpToolChanges
import sh.kettu.kit.client.mcpToolDiff
import sh.kettu.kit.client.stopMcp
import sh.kettu.kit.model.CommunityIds
import sh.kettu.kit.model.ConnectStart
import sh.kettu.kit.model.MarketAgents
import sh.kettu.kit.model.MarketConnection
import sh.kettu.kit.model.MarketConnectionChange
import sh.kettu.kit.model.MarketServer
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.MarketVersion
import sh.kettu.kit.model.McpCallRecord
import sh.kettu.kit.model.McpCheck
import sh.kettu.kit.model.McpCheckChange
import sh.kettu.kit.model.McpInstanceInfo
import sh.kettu.kit.model.McpProjects
import sh.kettu.kit.model.McpRun
import sh.kettu.kit.model.McpServerInsight
import sh.kettu.kit.model.McpServerLog
import sh.kettu.kit.model.McpTerminalApps
import sh.kettu.kit.model.McpTerminalRow
import sh.kettu.kit.model.McpToolChanges
import sh.kettu.kit.model.McpToolDiff
import sh.kettu.kit.model.hasRiskToolTags
import sh.kettu.kit.model.preselectSafeChangedTools
import sh.kettu.kit.model.McpToolsChange
import sh.kettu.kit.model.commandLine
import sh.kettu.kit.model.running
import sh.kettu.kit.model.withUrl
import kotlin.math.roundToInt

// ============================================================================
// McpServerDetailScreen: Single-page installed MCP server layout with D5
// ("Also in the terminal" grouped under "Who can use it"), expandable tools
// toggles, account card, and overflow menu sheets for Activity/Logs/Settings/Keys.
// ============================================================================

@Composable
fun McpServerDetailScreen(
    app: AppModel,
    host: HostModel,
    serverId: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val agentNames = remember(hostUi.agents) { hostUi.agents.associate { it.id to it.name } }
    val allAgentIds = remember(hostUi.agents) { hostUi.agents.map { it.id }.ifEmpty { listOf("claude-code", "codex") } }

    var settings by remember(host.id) { mutableStateOf(MarketSettings()) }
    var connection by remember(host.id, serverId) { mutableStateOf<MarketConnection?>(null) }
    var keyNames by remember(host.id) { mutableStateOf<Map<String, List<String>>>(emptyMap()) }
    var check by remember(host.id, serverId) { mutableStateOf<McpCheck?>(null) }
    var insight by remember(host.id, serverId) { mutableStateOf<McpServerInsight?>(null) }
    var instances by remember(host.id, serverId) { mutableStateOf<List<McpInstanceInfo>>(emptyList()) }
    var toolChanges by remember(host.id, serverId) { mutableStateOf<McpToolChanges?>(null) }
    var toolDiffs by remember(host.id, serverId) { mutableStateOf<List<McpToolDiff>>(emptyList()) }
    var terminalRows by remember(host.id) { mutableStateOf<List<McpTerminalRow>>(emptyList()) }

    var showAllTools by remember(host.id, serverId) { mutableStateOf(false) }
    var loading by remember(host.id, serverId) { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    // Overflow & modal sheet states
    var showOverflowMenu by remember { mutableStateOf(false) }
    var showDiffSheet by remember { mutableStateOf(false) }
    var showActivitySheet by remember { mutableStateOf(false) }
    var showLogsSheet by remember { mutableStateOf(false) }
    var showSettingsSheet by remember { mutableStateOf(false) }
    var showKeysSheet by remember { mutableStateOf(false) }
    var showTerminalAppsSheet by remember { mutableStateOf(false) }
    var terminalAction by remember { mutableStateOf<TerminalSheetAction?>(null) }
    var confirmRemove by remember { mutableStateOf(false) }
    var confirmUrl by remember { mutableStateOf<String?>(null) }
    var reconnectStage by remember { mutableStateOf<McpInstallFlowStage?>(null) }
    var availableUpdateVersion by remember(host.id, serverId) { mutableStateOf<String?>(null) }

    val server = remember(settings.mcp, serverId) { settings.mcp.firstOrNull { it.id == serverId } }

    suspend fun reloadDetail() {
        loading = true
        error = null
        runCatching {
            settings = runCatching { host.client.marketplace() }.getOrDefault(settings)
            val conns = runCatching { host.client.marketConnections() }.getOrDefault(emptyMap())
            connection = conns[serverId]
            keyNames = runCatching { host.client.marketKeys() }.getOrDefault(keyNames)
            check = runCatching { host.client.mcpChecks()[serverId] }.getOrNull()
            insight = runCatching { host.client.mcpInsight(serverId).firstOrNull() }.getOrNull()
            instances = runCatching { host.client.mcpInstances(serverId) }.getOrDefault(emptyList())
            terminalRows = runCatching { host.client.mcpTerminal() }.getOrDefault(terminalRows)
            val changes = runCatching { host.client.mcpToolChanges().firstOrNull { it.serverId == serverId } }.getOrNull()
            toolChanges = changes
            toolDiffs = if (changes != null && changes.count > 0) {
                runCatching { host.client.mcpToolDiff(serverId) }.getOrDefault(emptyList())
            } else {
                emptyList()
            }
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load MCP server") }
        loading = false
    }

    LaunchedEffect(host.id, serverId) { reloadDetail() }

    // Live events for connection, health checks, and tool diffs
    LaunchedEffect(host.id, serverId) {
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            MarketConnectionChange.fromEvent(obj)?.takeIf { it.serverId == serverId }?.let {
                connection = it.connection
                return@collect
            }
            McpCheckChange.fromEvent(obj)?.takeIf { it.serverId == serverId }?.let {
                check = it.check
                if (it.check is McpCheck.Connected) {
                    insight = runCatching { host.client.mcpInsight(serverId).firstOrNull() }.getOrNull()
                }
                return@collect
            }
            McpToolsChange.fromEvent(obj)?.takeIf { it.serverId == serverId }?.let { change ->
                toolChanges = change.changes
                toolDiffs = if ((change.changes?.count ?: 0) > 0) {
                    runCatching { host.client.mcpToolDiff(serverId) }.getOrDefault(emptyList())
                } else {
                    emptyList()
                }
                return@collect
            }
        }
    }

    fun updateServer(updated: MarketServer, triggerRecheck: Boolean = false) {
        scope.launch {
            busy = true
            error = null
            runCatching {
                settings = host.client.editMarketServers(put = listOf(updated), kept = settings.mcp)
                host.marketplaceState.markInstalledDirty()
                if (triggerRecheck) {
                    runCatching { host.client.checkMcp(updated.id) }
                }
            }.onFailure { error = it.message }
            busy = false
        }
    }

    fun startSignIn(srv: MarketServer) {
        val title = srv.title.ifBlank { srv.name }
        val agentsText = formatAgentScopeSummary(srv.agents, agentNames)
        val domain = extractOAuthDisplayDomain(serverUrl = srv.spec.url, fallback = title)
        // 浏览器 OAuth 需在主机端拉起浏览器，先弹出确认页（主按钮为“在 <电脑> 上继续”）再触发 market.connect
        if (srv.spec.oauthFlow == "browser") {
            reconnectStage = McpInstallFlowStage.ConfirmSignIn(
                serverId = srv.id,
                title = title,
                domain = domain,
                agentSummary = agentsText,
                isExpired = connection is MarketConnection.NeedsReconnect,
            )
            return
        }
        scope.launch {
            busy = true
            error = null
            runCatching {
                val res = host.client.marketConnect(srv.id, openOnHost = true)
                when (res) {
                    is ConnectStart.Browser -> {
                        reconnectStage = McpInstallFlowStage.WaitingBrowser(
                            serverId = srv.id,
                            title = title,
                            loginId = res.loginId,
                            authUrl = res.url,
                            domain = extractOAuthDisplayDomain(
                                authUrl = res.url,
                                serverUrl = srv.spec.url,
                                fallback = title,
                            ),
                            agentSummary = agentsText,
                            openedOnHost = res.openedOnHost,
                            isInstallFlow = false,
                        )
                    }
                    is ConnectStart.Device -> {
                        reconnectStage = McpInstallFlowStage.WaitingDevice(
                            serverId = srv.id,
                            title = title,
                            device = res,
                            domain = extractOAuthDisplayDomain(
                                authUrl = res.verificationUri,
                                serverUrl = srv.spec.url,
                                fallback = title,
                            ),
                        )
                    }
                    is ConnectStart.Open -> {
                        reloadDetail()
                        app.showToast(KettuStrings.tf("%@ connected", title))
                    }
                }
            }.onFailure { error = it.message ?: KettuStrings.t("Could not sign in") }
            busy = false
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        MarketTopBar(
            title = "",
            onBack = onBack,
            showDivider = false,
            trailing = {
                Box {
                    MarketIconButton(
                        icon = KettuIcon.More,
                        enabled = !busy,
                        onClick = { showOverflowMenu = true },
                    )
                    DropdownMenu(
                        expanded = showOverflowMenu,
                        onDismissRequest = { showOverflowMenu = false },
                        containerColor = colors.card,
                    ) {
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Check for updates"), color = colors.ink) },
                            onClick = {
                                showOverflowMenu = false
                                scope.launch {
                                    busy = true
                                    error = null
                                    runCatching {
                                        val srv = server
                                        val listingId = CommunityIds.listingOf(serverId)
                                        var foundUpdate: String? = null
                                        when {
                                            listingId != null -> {
                                                val ci = host.client.communityInstalled(refresh = true)
                                                host.marketplaceState.update { it.copy(communityInstalledState = ci) }
                                                foundUpdate = ci.standings[listingId]?.updateFrom(srv?.version)
                                            }
                                            srv?.source == "registry" -> {
                                                val catalog = host.client.marketCatalog(refresh = true)
                                                val remote = catalog.sections.asSequence()
                                                    .flatMap { it.items.asSequence() }
                                                    .firstOrNull { it.id == srv.id }
                                                val remoteVer = remote?.version?.takeIf { it.isNotBlank() }
                                                if (remoteVer != null &&
                                                    (srv.version.isNullOrBlank() || MarketVersion.compare(remoteVer, srv.version!!) > 0)
                                                ) {
                                                    foundUpdate = remoteVer
                                                }
                                            }
                                            else -> {
                                                host.client.checkMcp(serverId)
                                            }
                                        }
                                        reloadDetail()
                                        availableUpdateVersion = foundUpdate
                                        app.showToast(
                                            if (foundUpdate != null) KettuStrings.tf("Update v%@ available", foundUpdate)
                                            else KettuStrings.t("Up to date"),
                                        )
                                    }.onFailure { error = it.message }
                                    busy = false
                                }
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Re-check"), color = colors.ink) },
                            onClick = {
                                showOverflowMenu = false
                                scope.launch {
                                    busy = true
                                    runCatching {
                                        host.client.checkMcp(serverId)
                                        reloadDetail()
                                        app.showToast(KettuStrings.t("Checked server"))
                                    }.onFailure { error = it.message }
                                    busy = false
                                }
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Activity"), color = colors.ink) },
                            onClick = {
                                showOverflowMenu = false
                                showActivitySheet = true
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Logs"), color = colors.ink) },
                            onClick = {
                                showOverflowMenu = false
                                showLogsSheet = true
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Server settings"), color = colors.ink) },
                            onClick = {
                                showOverflowMenu = false
                                showSettingsSheet = true
                            },
                        )
                        if (server?.spec?.inputs.orEmpty().isNotEmpty() || keyNames[serverId].orEmpty().isNotEmpty()) {
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("Keys & secrets"), color = colors.ink) },
                                onClick = {
                                    showOverflowMenu = false
                                    showKeysSheet = true
                                },
                            )
                        }
                        if (terminalRows.isNotEmpty()) {
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("Terminal apps & backups"), color = colors.ink) },
                                onClick = {
                                    showOverflowMenu = false
                                    showTerminalAppsSheet = true
                                },
                            )
                        }
                        val discoverRoute = when {
                            CommunityIds.listingOf(serverId) != null ->
                                AppRoute.MarketItem(host.id, "community", CommunityIds.listingOf(serverId)!!)
                            server?.source == "registry" ->
                                AppRoute.MarketItem(host.id, "server", serverId)
                            else -> null
                        }
                        if (discoverRoute != null) {
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("View in Discover"), color = colors.ink) },
                                onClick = {
                                    showOverflowMenu = false
                                    onNavigate(discoverRoute)
                                },
                            )
                        }
                        if (server != null && !server.isFromPlugin) {
                            HorizontalDivider(color = colors.lineSubtle)
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("Uninstall"), color = colors.dangerStrong) },
                                onClick = {
                                    showOverflowMenu = false
                                    confirmRemove = true
                                },
                            )
                        }
                    }
                }
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item(key = "mcp_error") { MarketBanner(text = error!!, tone = "danger") }
            }

            if (availableUpdateVersion != null) {
                val updateDiscoverRoute = when {
                    CommunityIds.listingOf(serverId) != null ->
                        AppRoute.MarketItem(host.id, "community", CommunityIds.listingOf(serverId)!!)
                    server?.source == "registry" ->
                        AppRoute.MarketItem(host.id, "server", serverId)
                    else -> null
                }
                item(key = "mcp_update_banner") {
                    MarketGroupedCard(padding = PaddingValues(14.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(
                                modifier = Modifier.weight(1f).padding(end = 10.dp),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("Update available"),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.tf("Update v%@ available", availableUpdateVersion!!),
                                    style = KettuType.facts.copy(fontSize = 13.sp),
                                    color = colors.ink2,
                                )
                            }
                            if (updateDiscoverRoute != null) {
                                MarketTonalSmallButton(
                                    text = KettuStrings.t("View"),
                                    onClick = { onNavigate(updateDiscoverRoute) },
                                )
                            }
                        }
                    }
                }
            }

            if (loading && server == null) {
                item(key = "mcp_loading") { MarketLoadingCard(KettuStrings.t("Loading MCP server…")) }
                return@LazyColumn
            }

            if (server == null) {
                item(key = "mcp_missing") {
                    MarketGroupedCard {
                        Box(modifier = Modifier.padding(16.dp)) {
                            Text(
                                text = KettuStrings.t("This MCP server is no longer installed on this computer."),
                                style = KettuType.body,
                                color = colors.ink3,
                            )
                        }
                    }
                }
                return@LazyColumn
            }

            val title = server.title.ifBlank { server.name }
            val hasOAuth = server.spec.oauthFlow != null
            val needsSignIn = server.on && hasOAuth && connection !is MarketConnection.Connected
            val changeCount = toolChanges?.count ?: 0
            val shownCheck = McpCheck.shown(check = check, oauth = hasOAuth, connection = connection)
            val missingKeys = server.spec.inputs.filter { it.required && it.name !in keyNames[server.id].orEmpty() }

            // 1. Hero + status pill + primary fix CTA (matching m-and-gh)
            item(key = "mcp_hero") {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        MarketIconTile(
                            title = title,
                            siteUrl = server.spec.url,
                            fallbackIcon = KettuIcon.Mcp,
                            size = 68.dp,
                            cornerRadius = 16.dp,
                        )
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Text(
                                text = title,
                                style = KettuType.navTitle.copy(fontSize = 24.sp, fontWeight = FontWeight.SemiBold),
                                color = colors.ink,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                val publisherName = server.pluginTitle?.takeIf { it.isNotBlank() }
                                if (publisherName != null) {
                                    Text(
                                        text = "$publisherName · ${KettuStrings.t("MCP server")}",
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                } else {
                                    Text(
                                        text = KettuStrings.t("MCP server"),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                            }
                        }
                    }

                    // Status pill (real status only; no fabricated last-used timestamp)
                    val (pillText, pillTone) = when {
                        !server.on -> KettuStrings.t("Off") to "muted"
                        needsSignIn -> (
                            if (connection is MarketConnection.NeedsReconnect) KettuStrings.t("Sign-in expired")
                            else KettuStrings.t("Needs sign-in")
                        ) to "warn"
                        changeCount > 0 -> (
                            KettuStrings.tf("%lld tools changed", changeCount)
                        ) to "warn"
                        missingKeys.isNotEmpty() -> KettuStrings.t("Needs keys") to "warn"
                        shownCheck is McpCheck.Error -> KettuStrings.t("Could not reach") to "danger"
                        else -> KettuStrings.t("Ready") to "ok"
                    }
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        MarketStatusPill(text = pillText, tone = pillTone)
                        val errDetail = (shownCheck as? McpCheck.Error)?.detail
                        if (!errDetail.isNullOrBlank()) {
                            Text(
                                text = errDetail,
                                style = KettuType.facts,
                                color = colors.dangerStrong,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }

                    // Conditional primary fix button
                    when {
                        needsSignIn -> {
                            val cta = if (connection is MarketConnection.NeedsReconnect) {
                                KettuStrings.t("Sign in again")
                            } else {
                                KettuStrings.t("Sign in")
                            }
                            MarketPillButton(
                                text = cta,
                                variant = MarketPillButtonVariant.Primary,
                                loading = busy,
                                enabled = !busy,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = { startSignIn(server) },
                            )
                            val hintText = if (server.spec.oauthFlow == "device") {
                                KettuStrings.tf("%@ gives you a code, so you can do this on your phone", title)
                            } else {
                                KettuStrings.tf("%@ signs in through a browser on %@", title, hostUi.name)
                            }
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.Center,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                KettuIconView(
                                    icon = if (server.spec.oauthFlow == "device") KettuIcon.Phone else KettuIcon.Laptop,
                                    size = 13.dp,
                                    tint = colors.ink3,
                                )
                                Spacer(Modifier.width(5.dp))
                                Text(
                                    text = hintText,
                                    style = KettuType.tag.copy(fontSize = 12.sp),
                                    color = colors.ink3,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        changeCount > 0 -> {
                            MarketPillButton(
                                text = KettuStrings.tf("Review %lld tool changes", changeCount),
                                variant = MarketPillButtonVariant.Primary,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = { showDiffSheet = true },
                            )
                        }
                        missingKeys.isNotEmpty() -> {
                            MarketPillButton(
                                text = KettuStrings.t("Set up keys"),
                                variant = MarketPillButtonVariant.Primary,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = { showKeysSheet = true },
                            )
                        }
                    }
                }
            }

            // 2. Who can use it card (All your agents + D5 per-server "Also in the terminal")
            item(key = "mcp_who_can_use") {
                val isAllAgents = server.agents is MarketAgents.All
                val chosenIds = when (val a = server.agents) {
                    MarketAgents.All -> allAgentIds.toSet()
                    is MarketAgents.Some -> a.ids.toSet()
                }
                val terminalState = computeMcpServerTerminalState(
                    server = server,
                    terminalRows = terminalRows,
                    agentNames = agentNames,
                )

                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    MarketSectionHeader(title = KettuStrings.t("Who can use it"))
                    MarketGroupedCard {
                        val onToggleAllAgents: (Boolean) -> Unit = { all ->
                            val next = if (all) MarketAgents.All else MarketAgents.Some(allAgentIds)
                            updateServer(server.copy(agents = next))
                        }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .kettuSwitchRow(
                                    checked = isAllAgents,
                                    enabled = !busy,
                                    onCheckedChange = onToggleAllAgents,
                                )
                                .padding(horizontal = 14.dp, vertical = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = KettuStrings.t("All your agents"),
                                    style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.t("Agents you add later get it too"),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                            KettuSwitch(
                                checked = isAllAgents,
                                enabled = !busy,
                                onCheckedChange = onToggleAllAgents,
                                decorative = true,
                            )
                        }

                        if (!isAllAgents) {
                            allAgentIds.forEach { agId ->
                                MarketCardDivider()
                                val checked = agId in chosenIds
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable(enabled = !busy) {
                                            val next = if (checked) chosenIds - agId else chosenIds + agId
                                            updateServer(server.copy(agents = MarketAgents.Some(next.toList())))
                                        }
                                        .padding(horizontal = 12.dp, vertical = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Checkbox(
                                        checked = checked,
                                        enabled = !busy,
                                        onCheckedChange = { on ->
                                            val next = if (on) chosenIds + agId else chosenIds - agId
                                            updateServer(server.copy(agents = MarketAgents.Some(next.toList())))
                                        },
                                        colors = CheckboxDefaults.colors(checkedColor = colors.control),
                                    )
                                    Text(
                                        text = agentNames[agId] ?: agId,
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                    )
                                }
                            }
                        }

                        // D5：单服务“同时用于终端”开关（读写 MarketServer.terminal，绝不借单服务开关改写整机接管）
                        if (terminalRows.isNotEmpty()) {
                            MarketCardDivider()
                            val subtitleText = formatTerminalSwitchSubtitle(
                                state = terminalState,
                                hostName = hostUi.name,
                                isChinese = KettuStrings.isChinese(),
                            )
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { showTerminalAppsSheet = true }
                                    .padding(horizontal = 14.dp, vertical = 14.dp),
                                verticalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        Text(
                                            text = KettuStrings.t("Also in the terminal"),
                                            style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                                            color = colors.ink,
                                        )
                                        Text(
                                            text = subtitleText,
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                    }
                                    KettuSwitch(
                                        checked = terminalState.checked,
                                        enabled = !busy,
                                        label = KettuStrings.t("Also in the terminal"),
                                        onCheckedChange = { desired ->
                                            when (
                                                val action = decideMcpServerTerminalToggle(
                                                    server = server,
                                                    hasTerminalTakeover = terminalState.hasTerminalTakeover,
                                                    desiredChecked = desired,
                                                )
                                            ) {
                                                is McpTerminalToggleAction.UpdateServerTerminal -> {
                                                    scope.launch {
                                                        busy = true
                                                        error = null
                                                        runCatching {
                                                            settings = host.client.editMarketServers(
                                                                put = listOf(action.updatedServer),
                                                                kept = settings.mcp,
                                                            )
                                                            host.marketplaceState.markInstalledDirty()
                                                        }.onFailure { err ->
                                                            error = if (isUnsupportedServerTerminalError(err)) {
                                                                formatUnsupportedServerTerminalMessage(hostUi.name)
                                                            } else {
                                                                err.message
                                                            }
                                                        }
                                                        busy = false
                                                    }
                                                }
                                                is McpTerminalToggleAction.OpenTakeoverSetup -> {
                                                    val toEnable = action.serverToEnable
                                                    if (toEnable != null) {
                                                        scope.launch {
                                                            busy = true
                                                            error = null
                                                            runCatching {
                                                                settings = host.client.editMarketServers(
                                                                    put = listOf(toEnable),
                                                                    kept = settings.mcp,
                                                                )
                                                                host.marketplaceState.markInstalledDirty()
                                                            }.onFailure { err ->
                                                                error = if (isUnsupportedServerTerminalError(err)) {
                                                                    formatUnsupportedServerTerminalMessage(hostUi.name)
                                                                } else {
                                                                    err.message
                                                                }
                                                            }
                                                            busy = false
                                                            showTerminalAppsSheet = true
                                                        }
                                                    } else {
                                                        showTerminalAppsSheet = true
                                                    }
                                                }
                                                McpTerminalToggleAction.NoOp -> Unit
                                            }
                                        },
                                    )
                                }
                                if (terminalState.driftedRows.isNotEmpty()) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        MarketWarningInline(
                                            text = KettuStrings.tf(
                                                "%lld terminal config changed outside Kettu",
                                                terminalState.driftedRows.size,
                                            ),
                                        )
                                        Text(
                                            text = KettuStrings.t("Review"),
                                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                            color = colors.primaryInk,
                                            modifier = Modifier.clickable {
                                                terminalAction = TerminalSheetAction.ResolveDrift(
                                                    terminalState.driftedRows.first(),
                                                )
                                            },
                                        )
                                    }
                                }
                                Text(
                                    text = KettuStrings.t("Manage terminal apps"),
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.primaryInk,
                                    modifier = Modifier.clickable { showTerminalAppsSheet = true },
                                )
                            }
                        }
                    }
                }
            }

            // 3. Tools card (N of M on, first 5 tools with KettuSwitch, Show N more)
            item(key = "mcp_tools_card") {
                val tools = insight?.tools
                val offSet = server.toolsOff.toSet()
                val totalTools = tools?.size ?: 0
                val enabledTools = tools?.count { !it.off && it.name !in offSet } ?: 0

                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Tools"),
                            style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                        )
                        if (tools != null) {
                            Text(
                                text = KettuStrings.tf("%lld of %lld on", enabledTools, totalTools),
                                style = KettuType.facts.copy(fontSize = 13.sp),
                                color = colors.ink3,
                            )
                        }
                    }

                    MarketGroupedCard {
                        if (changeCount > 0) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { showDiffSheet = true }
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    MarketWarningInline(
                                        text = KettuStrings.tf("%lld tools changed", changeCount),
                                    )
                                    Text(
                                        text = KettuStrings.t("Agents won't see them until you review"),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                                MarketTonalSmallButton(
                                    text = KettuStrings.t("Review"),
                                    onClick = { showDiffSheet = true },
                                )
                            }
                            if (!tools.isNullOrEmpty()) MarketCardDivider()
                        }

                        when {
                            tools == null -> {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp, vertical = 14.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Text(
                                        text = KettuStrings.t("Run Re-check to load this server's tools."),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        modifier = Modifier.weight(1f),
                                    )
                                    MarketTonalSmallButton(
                                        text = KettuStrings.t("Re-check"),
                                        enabled = !busy,
                                        onClick = {
                                            scope.launch {
                                                busy = true
                                                runCatching {
                                                    host.client.checkMcp(server.id)
                                                    reloadDetail()
                                                }.onFailure { error = it.message }
                                                busy = false
                                            }
                                        },
                                    )
                                }
                            }
                            tools.isEmpty() -> {
                                Box(modifier = Modifier.padding(14.dp)) {
                                    Text(
                                        text = KettuStrings.t("This server exposes no tools."),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                            }
                            else -> {
                                val shown = if (showAllTools) tools else tools.take(5)
                                shown.forEachIndexed { idx, tool ->
                                    if (idx > 0) MarketCardDivider()
                                    val isOn = !tool.off && tool.name !in offSet
                                    val onToggleTool: (Boolean) -> Unit = { enabled ->
                                        val nextOff = offSet.toMutableSet()
                                        if (enabled) nextOff.remove(tool.name) else nextOff.add(tool.name)
                                        updateServer(server.withToolsOff(nextOff.sorted()))
                                    }
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .kettuSwitchRow(
                                                checked = isOn,
                                                enabled = !busy,
                                                onCheckedChange = onToggleTool,
                                            )
                                            .padding(horizontal = 14.dp, vertical = 12.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        Column(
                                            modifier = Modifier.weight(1f),
                                            verticalArrangement = Arrangement.spacedBy(2.dp),
                                        ) {
                                            Row(
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                Text(
                                                    text = tool.name,
                                                    style = KettuType.facts.copy(
                                                        fontFamily = FontFamily.Monospace,
                                                        fontSize = 14.sp,
                                                    ),
                                                    color = colors.ink,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                                if (tool.isHeld) {
                                                    KettuTag(
                                                        text = KettuStrings.t("Held"),
                                                        color = colors.warning,
                                                        background = colors.warningTint,
                                                    )
                                                }
                                            }
                                            if (showAllTools && tool.summary.isNotBlank()) {
                                                Text(
                                                    text = tool.summary,
                                                    style = KettuType.facts.copy(fontSize = 12.5.sp),
                                                    color = colors.ink3,
                                                    maxLines = 2,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                            }
                                        }
                                        KettuSwitch(
                                            checked = isOn,
                                            enabled = !busy,
                                            onCheckedChange = onToggleTool,
                                            decorative = true,
                                        )
                                    }
                                }
                                if (tools.size > 5) {
                                    MarketCardDivider()
                                    Box(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clickable { showAllTools = !showAllTools }
                                            .padding(horizontal = 14.dp, vertical = 14.dp),
                                    ) {
                                        Text(
                                            text = if (showAllTools) {
                                                KettuStrings.t("Show fewer")
                                            } else {
                                                KettuStrings.tf("Show %lld more", tools.size - 5)
                                            },
                                            style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                                            color = colors.primaryInk,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 4. Account card (OAuth servers only)
            if (hasOAuth) {
                item(key = "mcp_account_card") {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        MarketSectionHeader(title = KettuStrings.t("Account"))
                        MarketGroupedCard {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 14.dp, vertical = 14.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(3.dp),
                                ) {
                                    Text(
                                        text = when (connection) {
                                            is MarketConnection.Connected,
                                            is MarketConnection.NeedsReconnect,
                                            -> KettuStrings.tf("Signed in with %@", title)
                                            else -> KettuStrings.tf("Sign in with %@", title)
                                        },
                                        style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                                        color = colors.ink,
                                    )
                                    when (val c = connection) {
                                        is MarketConnection.Connected -> {
                                            Text(
                                                text = c.account?.takeIf { it.isNotBlank() }
                                                    ?: KettuStrings.t("Connected"),
                                                style = KettuType.facts,
                                                color = colors.ink3,
                                            )
                                        }
                                        is MarketConnection.NeedsReconnect -> {
                                            MarketWarningInline(
                                                text = c.reason.ifBlank { KettuStrings.t("Sign-in expired") },
                                            )
                                        }
                                        else -> {
                                            Text(
                                                text = KettuStrings.t("Not signed in yet"),
                                                style = KettuType.facts,
                                                color = colors.ink3,
                                            )
                                        }
                                    }
                                }
                                if (connection is MarketConnection.Connected) {
                                    MarketTonalSmallButton(
                                        text = KettuStrings.t("Sign out"),
                                        enabled = !busy,
                                        onClick = {
                                            scope.launch {
                                                busy = true
                                                runCatching {
                                                    host.client.disconnectServer(server.id)
                                                    host.marketplaceState.markInstalledDirty()
                                                    reloadDetail()
                                                }.onFailure { error = it.message }
                                                busy = false
                                            }
                                        },
                                    )
                                } else {
                                    MarketTonalSmallButton(
                                        text = if (connection is MarketConnection.NeedsReconnect) {
                                            KettuStrings.t("Sign in again")
                                        } else {
                                            KettuStrings.t("Sign in")
                                        },
                                        enabled = !busy,
                                        onClick = { startSignIn(server) },
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // 5. Turned on + Version / View in Discover card
            item(key = "mcp_state_version") {
                val discoverListingId = CommunityIds.listingOf(server.id)
                val canViewInDiscover = discoverListingId != null || server.source == "registry"
                val sourcePhrase = when (server.source) {
                    "registry" -> KettuStrings.t("from the official MCP Registry")
                    "community" -> KettuStrings.t("from Kettu Marketplace")
                    "imported" -> KettuStrings.t("imported from your agents")
                    "plugin" -> server.pluginTitle?.let { KettuStrings.tf("from plugin %@", it) }
                        ?: KettuStrings.t("from a Kettu plugin")
                    else -> KettuStrings.t("added manually")
                }

                MarketGroupedCard {
                    val onToggleServerOn: (Boolean) -> Unit = { on -> updateServer(server.copy(on = on)) }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .kettuSwitchRow(
                                checked = server.on,
                                enabled = !busy,
                                onCheckedChange = onToggleServerOn,
                            )
                            .padding(horizontal = 14.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = KettuStrings.t("Turned on"),
                                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                            )
                            Text(
                                text = KettuStrings.tf("On %@", hostUi.name),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                        KettuSwitch(
                            checked = server.on,
                            enabled = !busy,
                            onCheckedChange = onToggleServerOn,
                            decorative = true,
                        )
                    }
                    MarketCardDivider()
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = server.version?.takeIf { it.isNotBlank() }?.let {
                                    KettuStrings.tf("Version %@", it)
                                } ?: KettuStrings.t("Installed"),
                                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                            )
                            Text(
                                text = sourcePhrase,
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                        if (canViewInDiscover) {
                            Text(
                                text = KettuStrings.t("View in Discover"),
                                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                color = colors.primaryInk,
                                modifier = Modifier.clickable {
                                    if (discoverListingId != null) {
                                        onNavigate(AppRoute.MarketItem(host.id, "community", discoverListingId))
                                    } else {
                                        onNavigate(AppRoute.MarketItem(host.id, "server", server.id))
                                    }
                                },
                            )
                        }
                    }
                }
            }

            // 6. Uninstall card (or plugin-owned link)
            item(key = "mcp_uninstall") {
                MarketGroupedCard {
                    if (server.isFromPlugin) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = server.pluginId != null) {
                                    server.pluginId?.let { pid -> onNavigate(AppRoute.PluginHome(host.id, pid)) }
                                }
                                .padding(horizontal = 14.dp, vertical = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = KettuStrings.t("Managed by plugin"),
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.tf(
                                        "This MCP server belongs to plugin %@ and cannot be removed separately.",
                                        server.pluginTitle ?: server.pluginId ?: "",
                                    ),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                            if (server.pluginId != null) {
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.ink3)
                            }
                        }
                    } else {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = !busy) { confirmRemove = true }
                                .padding(horizontal = 14.dp, vertical = 14.dp),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Uninstall"),
                                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                                color = colors.dangerStrong,
                            )
                            Text(
                                text = KettuStrings.tf("Removes it from every agent on %@", hostUi.name),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    }
                }
            }
        }
    }

    // OAuth reconnect flow sheet
    reconnectStage?.let { stage ->
        MarketMcpInstallFlowSheet(
            app = app,
            hosts = listOf(host),
            activeHost = host,
            onSwitchHost = {},
            stage = stage,
            currentServers = settings.mcp,
            onStageChange = { reconnectStage = it },
            onSettingsUpdated = { settings = it },
            onDismiss = {
                reconnectStage = null
                scope.launch { reloadDetail() }
            },
            onTryInNewSession = { prompt ->
                reconnectStage = null
                onNavigate(AppRoute.NewSession(NewSessionTarget(hostId = host.id, draft = prompt)))
            },
        )
    }

    // Tool changes diff review sheet
    if (showDiffSheet && server != null) {
        val toolTagsByName = remember(insight) {
            insight?.tools.orEmpty().associate { it.name to it.tags }
        }
        McpToolDiffSheet(
            app = app,
            host = host,
            server = server,
            holds = toolChanges?.holds == true,
            diffs = toolDiffs,
            tagsByTool = toolTagsByName,
            onAccepted = {
                showDiffSheet = false
                scope.launch { reloadDetail() }
            },
            onDismiss = { showDiffSheet = false },
        )
    }

    // Activity sheet (from overflow menu)
    if (showActivitySheet && server != null) {
        McpActivitySheet(
            host = host,
            serverId = server.id,
            agentNames = agentNames,
            onDismiss = { showActivitySheet = false },
        )
    }

    // Logs sheet (from overflow menu)
    if (showLogsSheet && server != null) {
        McpLogsSheet(
            app = app,
            host = host,
            server = server,
            onDismiss = { showLogsSheet = false },
        )
    }

    // Advanced settings & instances sheet (from overflow menu)
    if (showSettingsSheet && server != null) {
        McpAdvancedSettingsSheet(
            app = app,
            host = host,
            server = server,
            instances = instances,
            projects = hostUi.projects,
            busy = busy,
            onSaveServer = { updated, recheck ->
                updateServer(updated, triggerRecheck = recheck)
                app.showToast(KettuStrings.t("Settings saved"))
            },
            onReloadInstances = {
                scope.launch {
                    instances = runCatching { host.client.mcpInstances(server.id) }.getOrDefault(instances)
                }
            },
            onDismiss = { showSettingsSheet = false },
        )
    }

    // Per-target terminal apps & backups sheet
    if (showTerminalAppsSheet) {
        McpTerminalAppsSheet(
            rows = terminalRows,
            agentNames = agentNames,
            onSwitch = { row, on ->
                showTerminalAppsSheet = false
                terminalAction = terminalSwitchAction(row, on)
            },
            onResolveDrift = { row ->
                showTerminalAppsSheet = false
                terminalAction = TerminalSheetAction.ResolveDrift(row)
            },
            onOpenBackups = { row ->
                showTerminalAppsSheet = false
                terminalAction = TerminalSheetAction.Backups(row)
            },
            onDismiss = { showTerminalAppsSheet = false },
        )
    }

    terminalAction?.let { action ->
        McpTerminalActionSheet(
            app = app,
            host = host,
            action = action,
            agentNames = agentNames,
            onDismiss = { terminalAction = null },
            onCompleted = {
                terminalAction = null
                scope.launch { terminalRows = runCatching { host.client.mcpTerminal() }.getOrDefault(terminalRows) }
            },
        )
    }

    if (showKeysSheet && server != null) {
        ServerKeysSheet(
            host = host,
            server = server,
            setKeys = keyNames[server.id].orEmpty().toSet(),
            onDismiss = { showKeysSheet = false },
            onSaved = { updatedKeys ->
                keyNames = updatedKeys
                showKeysSheet = false
                app.showToast(KettuStrings.t("Keys saved"))
                scope.launch { runCatching { host.client.checkMcp(server.id) } }
            },
        )
    }

    if (confirmRemove && server != null && !server.isFromPlugin) {
        AlertDialog(
            onDismissRequest = { confirmRemove = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.tf("Uninstall %@?", server.title.ifBlank { server.name }), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(KettuStrings.t("This MCP server and its stored secrets/tokens will be removed from this computer."), style = KettuType.facts, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmRemove = false
                        scope.launch {
                            runCatching {
                                host.client.editMarketServers(remove = listOf(server.id), kept = settings.mcp)
                                host.marketplaceState.markInstalledDirty()
                                app.showToast(KettuStrings.t("Server removed"))
                                onBack()
                            }.onFailure { error = it.message }
                        }
                    },
                ) { Text(KettuStrings.t("Uninstall"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemove = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }

    confirmUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                confirmUrl = null
                openMarketExternalUrl(context, url)
            },
            onDismiss = { confirmUrl = null },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun McpToolDiffSheet(
    app: AppModel,
    host: HostModel,
    server: MarketServer,
    holds: Boolean,
    diffs: List<McpToolDiff>,
    tagsByTool: Map<String, List<String>> = emptyMap(),
    onAccepted: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    // Preselect only safe (non-risk-tagged) tools; leave risk-tagged tools unchecked for explicit approval.
    val selected = remember(diffs, tagsByTool) {
        val safeNames = preselectSafeChangedTools(diffs, tagsByTool)
        mutableStateMapOf<String, Boolean>().apply {
            diffs.filter { it.kind != McpToolDiff.Kind.REMOVED }.forEach { diff ->
                put(diff.name, diff.name in safeNames)
            }
        }
    }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            MarketSheetHeader(
                title = KettuStrings.t("Tool changes to review"),
                onClose = onDismiss,
            )
            Text(
                text = if (holds) {
                    KettuStrings.t("Agents get the tools you check once you accept them; the rest stay held back.")
                } else {
                    KettuStrings.t("Accepting a change stops the notice; agents have these tools either way.")
                },
                style = KettuType.facts,
                color = colors.ink2,
            )
            if (!error.isNullOrBlank()) MarketBanner(text = error!!, tone = "danger")
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState()),
            ) {
                MarketGroupedCard {
                    diffs.forEachIndexed { idx, diff ->
                        if (idx > 0) MarketCardDivider()
                        val canAccept = diff.kind != McpToolDiff.Kind.REMOVED
                        val checked = selected[diff.name] ?: false
                        val toolTags = tagsByTool[diff.name].orEmpty()
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .then(
                                        if (canAccept) {
                                            Modifier.kettuSwitchRow(
                                                checked = checked,
                                                onCheckedChange = { selected[diff.name] = it },
                                            )
                                        } else {
                                            Modifier
                                        },
                                    ),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    Text(
                                        text = diff.name,
                                        style = KettuType.code.copy(fontWeight = FontWeight.SemiBold),
                                        color = colors.ink,
                                    )
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        modifier = Modifier.horizontalScroll(rememberScrollState()),
                                    ) {
                                        KettuTag(
                                            text = when (diff.kind) {
                                                McpToolDiff.Kind.ADDED -> KettuStrings.t("New")
                                                McpToolDiff.Kind.CHANGED -> KettuStrings.t("Changed")
                                                McpToolDiff.Kind.REMOVED -> KettuStrings.t("Removed")
                                            },
                                            color = when (diff.kind) {
                                                McpToolDiff.Kind.ADDED -> colors.primaryInk
                                                McpToolDiff.Kind.REMOVED -> colors.ink2
                                                McpToolDiff.Kind.CHANGED -> colors.warning
                                            },
                                            background = when (diff.kind) {
                                                McpToolDiff.Kind.ADDED -> colors.primaryBg
                                                McpToolDiff.Kind.REMOVED -> colors.subtle
                                                McpToolDiff.Kind.CHANGED -> colors.warningTint
                                            },
                                        )
                                        toolTags.forEach { tag ->
                                            val risky = hasRiskToolTags(listOf(tag))
                                            val tagLabel = when (tag.lowercase()) {
                                                "read-only" -> KettuStrings.t("Read-only")
                                                "changes" -> KettuStrings.t("Changes data")
                                                "deletes" -> KettuStrings.t("Deletes data")
                                                else -> tag
                                            }
                                            KettuTag(
                                                text = tagLabel,
                                                color = if (tag.equals("deletes", ignoreCase = true)) {
                                                    colors.dangerStrong
                                                } else if (risky) {
                                                    colors.warning
                                                } else {
                                                    colors.ink2
                                                },
                                                background = if (tag.equals("deletes", ignoreCase = true)) {
                                                    colors.dangerTint
                                                } else if (risky) {
                                                    colors.warningTint
                                                } else {
                                                    colors.subtle
                                                },
                                            )
                                        }
                                    }
                                }
                                if (canAccept) {
                                    KettuSwitch(
                                        checked = checked,
                                        onCheckedChange = { selected[diff.name] = it },
                                        decorative = true,
                                    )
                                }
                            }
                            if (diff.kind == McpToolDiff.Kind.REMOVED) {
                                Text(
                                    text = KettuStrings.t("Gone from the server; nothing to accept."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                            diff.descriptionLines.forEach { line ->
                                Text(
                                    text = "${if (line.added) "+" else "-"} ${line.text}",
                                    style = KettuType.facts,
                                    color = if (line.added) colors.success else colors.dangerStrong,
                                )
                            }
                            diff.parameterLines.forEach { line ->
                                Text(
                                    text = "${if (line.added) "+" else "-"} ${line.text}",
                                    style = KettuType.code.copy(fontSize = 11.sp),
                                    color = if (line.added) colors.success else colors.dangerStrong,
                                )
                            }
                        }
                    }
                }
            }
            val acceptList = diffs.filter {
                it.kind != McpToolDiff.Kind.REMOVED && (selected[it.name] == true)
            }.map { it.name }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                MarketPillButton(
                    text = KettuStrings.t("Keep all held"),
                    variant = MarketPillButtonVariant.Plain,
                    enabled = !busy,
                    onClick = onDismiss,
                )
                MarketPillButton(
                    text = KettuStrings.tf("Accept %lld", acceptList.size),
                    variant = MarketPillButtonVariant.Primary,
                    loading = busy,
                    enabled = !busy && acceptList.isNotEmpty(),
                    modifier = Modifier.weight(1f),
                    onClick = {
                        busy = true
                        error = null
                        scope.launch {
                            runCatching {
                                host.client.acceptMcpTools(server.id, acceptList)
                                host.marketplaceState.markInstalledDirty()
                                app.showToast(KettuStrings.t("Tools accepted"))
                                onAccepted()
                            }.onFailure { error = it.message }
                            busy = false
                        }
                    },
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun McpActivitySheet(
    host: HostModel,
    serverId: String,
    agentNames: Map<String, String>,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var calls by remember { mutableStateOf<List<McpCallRecord>>(emptyList()) }
    var failedOnly by remember { mutableStateOf(false) }
    var query by remember { mutableStateOf("") }
    var days by remember { mutableStateOf(7) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(failedOnly, query, days) {
        loading = true
        error = null
        val since = System.currentTimeMillis() - days.toLong() * 86_400_000L
        runCatchingActive {
            calls = host.client.mcpCalls(
                serverId = serverId,
                failed = failedOnly,
                since = since,
                query = query.trim().ifBlank { null },
            )
        }.onFailure { error = it.message }
        loading = false
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            MarketSheetHeader(title = KettuStrings.t("Activity"), onClose = onDismiss)
            MarketSearchField(
                value = query,
                onValueChange = { query = it },
                placeholder = KettuStrings.t("Filter by tool name…"),
            )
            Row(
                modifier = Modifier.horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                MarketFilterChip(
                    label = KettuStrings.t("All calls"),
                    selected = !failedOnly,
                    onClick = { failedOnly = false },
                )
                MarketFilterChip(
                    label = KettuStrings.t("Failed only"),
                    selected = failedOnly,
                    onClick = { failedOnly = true },
                )
                listOf(1 to "24h", 7 to KettuStrings.t("7d"), 30 to KettuStrings.t("30d")).forEach { (d, label) ->
                    MarketFilterChip(
                        label = label,
                        selected = days == d,
                        onClick = { days = d },
                    )
                }
            }
            if (!error.isNullOrBlank()) MarketBanner(text = error!!, tone = "danger")
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState()),
            ) {
                when {
                    loading -> MarketLoadingCard(KettuStrings.t("Loading activity…"))
                    calls.isEmpty() -> {
                        MarketGroupedCard {
                            Box(modifier = Modifier.padding(16.dp)) {
                                Text(
                                    text = KettuStrings.t("No tool calls recorded in this window."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                    }
                    else -> {
                        MarketGroupedCard {
                            calls.take(100).forEachIndexed { idx, rec ->
                                if (idx > 0) MarketCardDivider()
                                val isOk = rec.result == "ok"
                                val caller = when {
                                    !rec.app.isNullOrBlank() -> McpTerminalApps.NAMES[rec.app] ?: rec.app!!
                                    !rec.folder.isNullOrBlank() -> KettuStrings.tf("Terminal · %@", rec.folder!!.substringAfterLast('/'))
                                    !rec.agentId.isNullOrBlank() -> agentNames[rec.agentId] ?: rec.agentId!!
                                    else -> KettuStrings.t("Session")
                                }
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp, vertical = 10.dp),
                                    verticalArrangement = Arrangement.spacedBy(3.dp),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Text(
                                            text = rec.tool,
                                            style = KettuType.code.copy(fontWeight = FontWeight.SemiBold),
                                            color = colors.ink,
                                        )
                                        KettuTag(
                                            text = rec.result,
                                            color = if (isOk) colors.success else colors.dangerStrong,
                                            background = if (isOk) colors.successTint else colors.dangerTint,
                                        )
                                    }
                                    Text(
                                        text = "$caller · ${rec.ms.roundToInt()} ms · ${formatMarketBytes(rec.bytes)} · ${formatRelativeMillis(rec.at)}",
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                    )
                                    rec.error?.takeIf { it.isNotBlank() }?.let { errText ->
                                        SelectionContainer {
                                            Text(text = errText, style = KettuType.facts, color = colors.dangerStrong)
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
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun McpLogsSheet(
    app: AppModel,
    host: HostModel,
    server: MarketServer,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var logs by remember { mutableStateOf<List<McpServerLog>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }

    suspend fun loadLogs() {
        loading = true
        error = null
        runCatching { logs = host.client.mcpLogs(server.id) }
            .onFailure { error = it.message }
        loading = false
    }

    LaunchedEffect(server.id) { loadLogs() }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            MarketSheetHeader(title = KettuStrings.t("Logs"), onClose = onDismiss)
            if (!error.isNullOrBlank()) MarketBanner(text = error!!, tone = "danger")
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                when {
                    loading -> MarketLoadingCard(KettuStrings.t("Loading logs…"))
                    server.spec.isRemote && logs.isEmpty() -> {
                        MarketGroupedCard {
                            Box(modifier = Modifier.padding(16.dp)) {
                                Text(
                                    text = KettuStrings.t("Remote HTTP servers do not emit local stderr logs. Check Activity for call errors."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                    }
                    logs.isEmpty() -> {
                        MarketGroupedCard {
                            Box(modifier = Modifier.padding(16.dp)) {
                                Text(
                                    text = KettuStrings.t("No stderr logs captured yet."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                    }
                    else -> {
                        logs.forEach { log ->
                            MarketGroupedCard {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(14.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Column(modifier = Modifier.weight(1f)) {
                                            Text(
                                                text = log.folder.ifBlank { log.instance },
                                                style = KettuType.rowTitle,
                                                color = colors.ink,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                            Text(
                                                text = if (log.running) KettuStrings.t("Running") else KettuStrings.t("Stopped"),
                                                style = KettuType.tag,
                                                color = if (log.running) colors.success else colors.ink3,
                                            )
                                        }
                                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                            if (log.text.isNotBlank()) {
                                                KettuButton(
                                                    text = KettuStrings.t("Copy"),
                                                    style = KettuButtonStyle.Ghost,
                                                    compact = true,
                                                    onClick = {
                                                        clipboard.setText(AnnotatedString(log.text))
                                                        app.showToast(KettuStrings.t("Copied"))
                                                    },
                                                )
                                            }
                                            if (log.running) {
                                                KettuButton(
                                                    text = KettuStrings.t("Stop"),
                                                    style = KettuButtonStyle.Danger,
                                                    compact = true,
                                                    onClick = {
                                                        scope.launch {
                                                            runCatching {
                                                                host.client.stopMcp(server.id, log.instance)
                                                                loadLogs()
                                                            }.onFailure { error = it.message }
                                                        }
                                                    },
                                                )
                                            }
                                        }
                                    }
                                    Box(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(10.dp))
                                            .background(colors.codeBlock)
                                            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                                            .padding(10.dp),
                                    ) {
                                        SelectionContainer {
                                            Text(
                                                text = log.text.ifBlank { KettuStrings.t("(empty)") },
                                                style = KettuType.code.copy(fontSize = 11.sp, lineHeight = 16.sp),
                                                color = colors.ink2,
                                            )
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
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun McpAdvancedSettingsSheet(
    app: AppModel,
    host: HostModel,
    server: MarketServer,
    instances: List<McpInstanceInfo>,
    projects: List<sh.kettu.kit.model.ProjectInfo>,
    busy: Boolean,
    onSaveServer: (MarketServer, triggerRecheck: Boolean) -> Unit,
    onReloadInstances: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var endpointDraft by remember(server.id, server.spec) { mutableStateOf(server.spec.commandLine) }
    var endpointError by remember { mutableStateOf<String?>(null) }
    val canEditEndpoint = server.source == "manual" || server.source == "imported"

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp)
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            MarketSheetHeader(title = KettuStrings.t("Server settings"), onClose = onDismiss)

            // 1. Server URL / command
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                MarketSectionHeader(title = if (server.spec.isRemote) KettuStrings.t("Server URL") else KettuStrings.t("Command"))
                MarketGroupedCard {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (canEditEndpoint) {
                            MarketTextField(
                                value = endpointDraft,
                                onValueChange = {
                                    endpointDraft = it
                                    endpointError = null
                                },
                                placeholder = if (server.spec.isRemote) "https://mcp.example.com/mcp" else "npx -y @org/server",
                                mono = true,
                            )
                            if (!endpointError.isNullOrBlank()) {
                                MarketBanner(text = endpointError!!, tone = "danger")
                            }
                            KettuButton(
                                text = KettuStrings.t("Save & re-check"),
                                compact = true,
                                enabled = !busy && endpointDraft.trim() != server.spec.commandLine,
                                onClick = {
                                    val nextSpec = if (server.spec.isRemote) {
                                        server.spec.withUrl(endpointDraft)
                                    } else {
                                        server.spec.running(endpointDraft)
                                    }
                                    if (nextSpec == null) {
                                        endpointError = KettuStrings.t("Invalid URL or command syntax.")
                                    } else {
                                        onSaveServer(server.copy(spec = nextSpec), true)
                                    }
                                },
                            )
                        } else {
                            SelectionContainer {
                                Text(text = server.spec.commandLine, style = KettuType.code, color = colors.ink2)
                            }
                        }
                    }
                }
            }

            // 2. Project scope
            if (projects.isNotEmpty()) {
                val scopeMode = server.projects?.mode ?: "all"
                val scopePaths = server.projects?.paths.orEmpty().toSet()
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    MarketSectionHeader(title = KettuStrings.t("Projects"))
                    MarketGroupedCard {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Row(
                                modifier = Modifier.horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                listOf(
                                    "all" to KettuStrings.t("All projects"),
                                    "only" to KettuStrings.t("Only selected"),
                                    "except" to KettuStrings.t("All except"),
                                ).forEach { (m, label) ->
                                    MarketFilterChip(
                                        label = label,
                                        selected = scopeMode == m,
                                        onClick = {
                                            val next = if (m == "all") null else McpProjects(mode = m, paths = scopePaths.toList())
                                            onSaveServer(server.withProjects(next), false)
                                        },
                                    )
                                }
                            }
                            if (scopeMode != "all") {
                                projects.forEachIndexed { idx, p ->
                                    if (idx > 0) MarketCardDivider(startIndent = 0.dp)
                                    val checked = p.path in scopePaths
                                    val onToggleScopePath: (Boolean) -> Unit = { on ->
                                        val nextPaths = if (on) scopePaths + p.path else scopePaths - p.path
                                        onSaveServer(
                                            server.withProjects(McpProjects(mode = scopeMode, paths = nextPaths.toList())),
                                            false,
                                        )
                                    }
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .kettuSwitchRow(checked = checked, onCheckedChange = onToggleScopePath)
                                            .padding(vertical = 6.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Text(
                                            text = p.name.ifBlank { p.path.substringAfterLast('/') },
                                            style = KettuType.facts,
                                            color = colors.ink,
                                            modifier = Modifier.weight(1f),
                                        )
                                        KettuSwitch(
                                            checked = checked,
                                            onCheckedChange = onToggleScopePath,
                                            decorative = true,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 3. Run mode
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                MarketSectionHeader(title = KettuStrings.t("How it runs"))
                MarketGroupedCard {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        val currentMode = server.runMode
                        Row(
                            modifier = Modifier.horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            listOf(
                                "session" to KettuStrings.t("Per session"),
                                "folder" to KettuStrings.t("Shared per folder"),
                                "all" to KettuStrings.t("Shared by all"),
                                "agent" to KettuStrings.t("Direct to agent"),
                            ).forEach { (m, label) ->
                                MarketFilterChip(
                                    label = label,
                                    selected = currentMode == m,
                                    onClick = {
                                        val nextRun = (server.run ?: McpRun()).copy(mode = m)
                                        onSaveServer(server.withRun(nextRun), false)
                                    },
                                )
                            }
                        }
                        if (currentMode == "agent") {
                            MarketBanner(
                                text = KettuStrings.t("Direct to agent bypasses Kettu's proxy. Secrets are passed at session start and calls/tool toggles are not filtered by Kettu."),
                                tone = "warn",
                            )
                        }
                        Text(
                            text = KettuStrings.tf("Idle timeout: %lld min · Start timeout: %lld s", server.idleMinutes, server.startSeconds),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                }
            }

            // 4. Active instances
            if (instances.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    MarketSectionHeader(title = KettuStrings.t("Running instances"), count = instances.size)
                    MarketGroupedCard {
                        instances.forEachIndexed { idx, inst ->
                            if (idx > 0) MarketCardDivider()
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 14.dp, vertical = 11.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                MarketStatusDot(tone = if (inst.running) "ok" else "idle")
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = inst.folder.ifBlank { inst.sharing },
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        text = listOfNotNull(
                                            inst.sharing,
                                            inst.lastCallAt?.let { formatRelativeMillis(it) },
                                        ).joinToString(" · "),
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                    )
                                }
                                if (inst.running) {
                                    KettuButton(
                                        text = KettuStrings.t("Stop"),
                                        style = KettuButtonStyle.Danger,
                                        compact = true,
                                        onClick = {
                                            scope.launch {
                                                runCatching {
                                                    host.client.stopMcp(server.id, inst.id)
                                                    onReloadInstances()
                                                    app.showToast(KettuStrings.t("Stopped"))
                                                }
                                            }
                                        },
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun McpTerminalAppsSheet(
    rows: List<McpTerminalRow>,
    agentNames: Map<String, String>,
    onSwitch: (McpTerminalRow, Boolean) -> Unit,
    onResolveDrift: (McpTerminalRow) -> Unit,
    onOpenBackups: (McpTerminalRow) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            MarketSheetHeader(title = KettuStrings.t("Terminal apps & backups"), onClose = onDismiss)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState()),
            ) {
                MarketGroupedCard {
                    rows.forEachIndexed { idx, row ->
                        if (idx > 0) MarketCardDivider()
                        val title = McpTerminalApps.displayName(row.target, agentNames[row.target])
                        val sub = when {
                            row.unsupported == "no-bridge" -> KettuStrings.t("Bridge unavailable")
                            row.unsupported != null -> KettuStrings.t("Format not supported")
                            row.error != null -> KettuStrings.tf("Cannot read config (%@)", row.error!!)
                            row.changed > 0 -> KettuStrings.tf("%lld entries changed outside Kettu", row.changed)
                            row.on -> KettuStrings.t("Using Kettu's servers")
                            row.own > 0 -> KettuStrings.tf("%lld own servers", row.own)
                            else -> row.file
                        }
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .kettuSwitchRow(
                                        checked = row.on,
                                        enabled = !row.switchDisabled,
                                        onCheckedChange = { on -> onSwitch(row, on) },
                                    ),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(text = title, style = KettuType.rowTitle, color = colors.ink)
                                    Text(
                                        text = sub,
                                        style = KettuType.facts,
                                        color = if (row.error != null) colors.dangerStrong else colors.ink3,
                                    )
                                }
                                KettuSwitch(
                                    checked = row.on,
                                    enabled = !row.switchDisabled,
                                    // It moves once the change was confirmed and done, not here.
                                    onCheckedChange = { on -> onSwitch(row, on) },
                                    decorative = true,
                                )
                            }
                            if (row.changed > 0 || row.backedUpAt != null) {
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    if (row.changed > 0) {
                                        MarketTonalSmallButton(
                                            text = KettuStrings.t("Resolve changes"),
                                            onClick = { onResolveDrift(row) },
                                        )
                                    }
                                    if (row.backedUpAt != null) {
                                        TextButton(onClick = { onOpenBackups(row) }) {
                                            Text(KettuStrings.t("Backups"), color = colors.primaryInk)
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
}
