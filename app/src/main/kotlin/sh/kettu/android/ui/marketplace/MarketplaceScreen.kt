package cn.sparkon.tutti.ui.marketplace

import android.graphics.RenderEffect
import android.graphics.Shader
import android.os.Build
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asComposeRenderEffect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.isSystemAnimationEnabled
import sh.kettu.kit.client.addCommunityWorkflow
import sh.kettu.kit.client.addSkill
import sh.kettu.kit.client.applyPluginUpdate
import sh.kettu.kit.client.builtinSkills
import sh.kettu.kit.client.bundleCancel
import sh.kettu.kit.client.bundlePrepare
import sh.kettu.kit.client.cancelConnect
import sh.kettu.kit.client.checkPluginUpdates
import sh.kettu.kit.client.checkSkillUpdates
import sh.kettu.kit.client.communityInstalled
import sh.kettu.kit.client.communityListing
import sh.kettu.kit.client.discardPlugin
import sh.kettu.kit.client.discoverMcp
import sh.kettu.kit.client.dismissMcpNotice
import sh.kettu.kit.client.editMarketServers
import sh.kettu.kit.client.inspectPlugin
import sh.kettu.kit.client.marketCatalog
import sh.kettu.kit.client.marketCommunity
import sh.kettu.kit.client.marketConnect
import sh.kettu.kit.client.marketConnections
import sh.kettu.kit.client.marketKeys
import sh.kettu.kit.client.marketPublished
import sh.kettu.kit.client.marketSearch
import sh.kettu.kit.client.marketSkills
import sh.kettu.kit.client.marketplace
import sh.kettu.kit.client.mcpChecks
import sh.kettu.kit.client.mcpInsight
import sh.kettu.kit.client.mcpRetry
import sh.kettu.kit.client.mcpStatus
import sh.kettu.kit.client.mcpTerminal
import sh.kettu.kit.client.mcpToolChanges
import sh.kettu.kit.client.ownPlugins
import sh.kettu.kit.client.plugins
import sh.kettu.kit.client.setBuiltInSkillsOff
import sh.kettu.kit.client.setMarketSkills
import sh.kettu.kit.client.setPluginEnabled
import sh.kettu.kit.client.setWorkflowEnabled
import sh.kettu.kit.client.workflows
import sh.kettu.kit.core.str
import sh.kettu.kit.model.AgentOwnPlugins
import sh.kettu.kit.model.BuiltInSkill
import sh.kettu.kit.model.BundlePlan
import sh.kettu.kit.model.CatalogServer
import sh.kettu.kit.model.CommunityDirectory
import sh.kettu.kit.model.CommunityIds
import sh.kettu.kit.model.CommunityInstalled
import sh.kettu.kit.model.CommunityItem
import sh.kettu.kit.model.CommunityListing
import sh.kettu.kit.model.ConnectStart
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.MarketCatalog
import sh.kettu.kit.model.MarketConnection
import sh.kettu.kit.model.MarketConnectionChange
import sh.kettu.kit.model.MarketPublished
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.MarketSkills
import sh.kettu.kit.model.McpCheck
import sh.kettu.kit.model.McpCheckChange
import sh.kettu.kit.model.McpDiscovery
import sh.kettu.kit.model.McpDiscoveryRow
import sh.kettu.kit.model.McpServerInsight
import sh.kettu.kit.model.McpStatus
import sh.kettu.kit.model.McpTerminalRow
import sh.kettu.kit.model.McpToolChanges
import sh.kettu.kit.model.McpToolsChange
import sh.kettu.kit.model.PluginPlan
import sh.kettu.kit.model.PluginSource
import sh.kettu.kit.model.SkillSource
import sh.kettu.kit.model.SkillUpdateInfo
import sh.kettu.kit.model.WorkflowEntry

/** Device-code OAuth modal payload for reconnect from Installed. */
private data class DeviceAuthSession(
    val serverId: String,
    val title: String,
    val device: ConnectStart.Device,
)

/** MCP import/paste modal payload. */
private data class McpImportSheetState(
    val rows: List<McpDiscoveryRow>,
    val isAddMode: Boolean,
    val givenRowId: String? = null,
)

/** Bundles transient modal/sheet states into one object to keep MarketplaceScreen bytecode compact. */
private class MarketplaceModalState {
    var showHostPicker by mutableStateOf(false)
    var installFlowStage by mutableStateOf<McpInstallFlowStage?>(null)
    var bundlePlan by mutableStateOf<Pair<CommunityItem, BundlePlan>?>(null)
    var pluginPlan by mutableStateOf<PluginPlan?>(null)
    var deviceAuth by mutableStateOf<DeviceAuthSession?>(null)
    var showAddMenu by mutableStateOf(false)
    var addSheetMode by mutableStateOf<String?>(null)
    var showFolderAddSheet by mutableStateOf(false)
    var showImportAgentsSheet by mutableStateOf(false)
    var importSheetState by mutableStateOf<McpImportSheetState?>(null)
    var terminalSheetAction by mutableStateOf<TerminalSheetAction?>(null)
    var confirmUrl by mutableStateOf<String?>(null)
    var snackbarState by mutableStateOf<Pair<String, (() -> Unit)?>?>(null)
    var skillAgentsTargetId by mutableStateOf<String?>(null)
}

/**
 * Top-level Marketplace shell with two spaces (Discover and Installed) and a top-right avatar
 * button leading to Your page (D1).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MarketplaceScreen(
    app: AppModel,
    host: HostModel,
    initialTab: MarketTabKind = MarketTabKind.Discover,
    initialFilter: String? = null,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val appState by app.state.collectAsState()
    val accountStatus by app.account.status.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val locale = if (KettuStrings.isChinese()) "zh-CN" else "en"

    var activeHostId by remember(host.id) { mutableStateOf(host.id) }
    val activeHost = appState.hosts.firstOrNull { it.id == activeHostId } ?: host
    val hostUi by activeHost.state.collectAsState()
    val agentNames = remember(hostUi.agents) { hostUi.agents.associate { it.id to it.name } }

    var selectedTab by remember(initialTab) { mutableStateOf(initialTab) }
    var searchQuery by remember { mutableStateOf("") }
    var discoverFilter by remember(initialFilter) {
        mutableStateOf(
            when (initialFilter?.lowercase()) {
                "plugins" -> DiscoverKindFilter.Plugins
                "skills" -> DiscoverKindFilter.Skills
                "mcp" -> DiscoverKindFilter.Mcp
                "workflows" -> DiscoverKindFilter.Workflows
                else -> DiscoverKindFilter.All
            },
        )
    }
    var expandedDiscoverSection by remember(activeHost.id) { mutableStateOf<DiscoverSectionId?>(null) }
    var installedFilter by remember(initialFilter) {
        mutableStateOf(
            when (initialFilter?.lowercase()) {
                "plugins" -> InstalledKindFilter.Plugins
                "mcp" -> InstalledKindFilter.Mcp
                "skills" -> InstalledKindFilter.Skills
                "workflows" -> InstalledKindFilter.Workflows
                else -> InstalledKindFilter.All
            },
        )
    }

    // Core Marketplace datasets
    var catalog by remember(activeHost.id) { mutableStateOf<MarketCatalog?>(null) }
    var searchResults by remember(activeHost.id) { mutableStateOf<List<CatalogServer>?>(null) }
    var skillsCatalog by remember(activeHost.id) { mutableStateOf<MarketSkills?>(null) }
    var community by remember(activeHost.id) { mutableStateOf<CommunityDirectory?>(null) }
    var communityItems by remember(activeHost.id) { mutableStateOf<List<CommunityItem>>(emptyList()) }
    var communityNext by remember(activeHost.id) { mutableStateOf<String?>(null) }
    var loadingMoreCommunity by remember(activeHost.id) { mutableStateOf(false) }
    var communityInstalledState by remember(activeHost.id) { mutableStateOf<CommunityInstalled?>(null) }

    var settings by remember(activeHost.id) { mutableStateOf(MarketSettings()) }
    var connections by remember(activeHost.id) { mutableStateOf<Map<String, MarketConnection>>(emptyMap()) }
    var keyNames by remember(activeHost.id) { mutableStateOf<Map<String, List<String>>>(emptyMap()) }
    var mcpStatus by remember(activeHost.id) { mutableStateOf<McpStatus?>(null) }
    var mcpChecks by remember(activeHost.id) { mutableStateOf<Map<String, McpCheck>>(emptyMap()) }
    var mcpInsights by remember(activeHost.id) { mutableStateOf<Map<String, McpServerInsight>>(emptyMap()) }
    var mcpToolChanges by remember(activeHost.id) { mutableStateOf<Map<String, McpToolChanges>>(emptyMap()) }
    var mcpDiscovery by remember(activeHost.id) { mutableStateOf<McpDiscovery?>(null) }
    var mcpTerminalRows by remember(activeHost.id) { mutableStateOf<List<McpTerminalRow>>(emptyList()) }

    var installedPlugins by remember(activeHost.id) { mutableStateOf<List<InstalledKettuPlugin>>(emptyList()) }
    var ownPlugins by remember(activeHost.id) { mutableStateOf<AgentOwnPlugins?>(null) }
    var builtInSkills by remember(activeHost.id) { mutableStateOf<List<BuiltInSkill>>(emptyList()) }
    var skillUpdates by remember(activeHost.id) { mutableStateOf<List<SkillUpdateInfo>>(emptyList()) }
    var updatingAll by remember(activeHost.id) { mutableStateOf(false) }
    var published by remember(activeHost.id) { mutableStateOf<MarketPublished?>(null) }
    var workflowList by remember(activeHost.id) { mutableStateOf<List<WorkflowEntry>>(emptyList()) }

    var loading by remember(activeHost.id) { mutableStateOf(true) }
    var refreshing by remember(activeHost.id) { mutableStateOf(false) }
    var error by remember(activeHost.id) { mutableStateOf<String?>(null) }
    var installingKeys by remember(activeHost.id) { mutableStateOf<Set<String>>(emptySet()) }

    // Modal & overlay states (bundled in a single state holder to stay well below DEX register limits)
    val modals = remember { MarketplaceModalState() }

    fun kindQueryParam(filter: DiscoverKindFilter): String? = when (filter) {
        DiscoverKindFilter.Plugins -> "agent-plugin"
        DiscoverKindFilter.Skills -> "skill"
        DiscoverKindFilter.Mcp -> "mcp-server"
        DiscoverKindFilter.Workflows -> "workflow"
        DiscoverKindFilter.All -> null
    }

    suspend fun reloadMcpManaged() {
        mcpStatus = runCatching { activeHost.client.mcpStatus() }.getOrNull()
        mcpChecks = runCatching { activeHost.client.mcpChecks() }.getOrDefault(mcpChecks)
        mcpInsights = runCatching { activeHost.client.mcpInsight().associateBy { it.serverId } }.getOrDefault(mcpInsights)
        mcpToolChanges = runCatching { activeHost.client.mcpToolChanges().associateBy { it.serverId } }.getOrDefault(mcpToolChanges)
        mcpDiscovery = runCatching { activeHost.client.discoverMcp() }.getOrNull()
        mcpTerminalRows = runCatching { activeHost.client.mcpTerminal() }.getOrDefault(emptyList())
    }

    suspend fun reloadCore(refreshRemote: Boolean = false) {
        if (refreshRemote) refreshing = true else loading = true
        error = null
        runCatching {
            settings = runCatching { activeHost.client.marketplace() }.getOrDefault(settings)
            connections = runCatching { activeHost.client.marketConnections() }.getOrDefault(connections)
            keyNames = runCatching { activeHost.client.marketKeys() }.getOrDefault(keyNames)
            installedPlugins = runCatching { activeHost.client.plugins() }.getOrDefault(emptyList())
            ownPlugins = runCatching { activeHost.client.ownPlugins(refresh = refreshRemote) }.getOrNull()
            workflowList = runCatching { activeHost.client.workflows() }.getOrDefault(emptyList())
            reloadMcpManaged()
            catalog = runCatching { activeHost.client.marketCatalog(refresh = refreshRemote) }.getOrNull()
            skillsCatalog = runCatching { activeHost.client.marketSkills(refresh = refreshRemote) }.getOrNull()
            builtInSkills = runCatching {
                activeHost.client.builtinSkills().skills.map { info ->
                    BuiltInSkill(
                        name = info.name,
                        description = info.description,
                        enabled = info.enabled,
                        group = info.group,
                        disabledByGroup = info.disabledByGroup,
                    )
                }
            }.getOrDefault(skillsCatalog?.builtIn.orEmpty())
            skillUpdates = runCatching { activeHost.client.checkSkillUpdates().updates.values.toList() }
                .getOrDefault(skillUpdates)
            communityInstalledState = runCatching { activeHost.client.communityInstalled(refresh = refreshRemote) }.getOrNull()
            val comm = runCatching {
                activeHost.client.marketCommunity(
                    query = searchQuery.trim().ifBlank { null },
                    kind = kindQueryParam(discoverFilter),
                    refresh = refreshRemote,
                )
            }.getOrNull()
            if (comm != null) {
                community = comm
                communityItems = comm.items
                communityNext = comm.next
            }
            // Fetch published summary in background so the top-right avatar badge dot stays accurate.
            published = runCatching { activeHost.client.marketPublished() }.getOrNull()
            MarketRouteCache.seedFromCatalog(
                hostId = activeHost.id,
                catalog = catalog,
                searchResults = searchResults,
                skillsCatalog = skillsCatalog,
                communityList = communityItems,
            )
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load Marketplace") }
        loading = false
        refreshing = false
    }

    LaunchedEffect(activeHost.id) { reloadCore() }

    LaunchedEffect(modals.snackbarState) {
        if (modals.snackbarState != null) {
            delay(5000L)
            modals.snackbarState = null
        }
    }

    // Live search and kind filtering
    LaunchedEffect(activeHost.id, searchQuery, discoverFilter) {
        val q = searchQuery.trim()
        delay(220L)
        searchResults = if (q.isNotEmpty()) {
            runCatching { activeHost.client.marketSearch(q).items }.getOrNull()
        } else {
            null
        }
        runCatching {
            activeHost.client.marketCommunity(
                query = q.ifBlank { null },
                // Keep all kinds fetched during search so per-kind chip counts are accurate.
                kind = if (q.isNotEmpty()) null else kindQueryParam(discoverFilter),
            )
        }.onSuccess { res ->
            community = res
            communityItems = res.items
            communityNext = res.next
            MarketRouteCache.seedFromCatalog(
                hostId = activeHost.id,
                catalog = catalog,
                searchResults = searchResults,
                skillsCatalog = skillsCatalog,
                communityList = res.items,
            )
        }
    }

    // Live host events
    LaunchedEffect(activeHost.id) {
        activeHost.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            MarketConnectionChange.fromEvent(obj)?.let { change ->
                connections = connections + (change.serverId to change.connection)
                val active = modals.deviceAuth
                if (active != null && active.serverId == change.serverId) {
                    when (val conn = change.connection) {
                        is MarketConnection.Connected -> {
                            modals.deviceAuth = null
                            app.showToast(KettuStrings.tf("%@ connected", active.title))
                        }
                        is MarketConnection.Error -> {
                            error = change.error ?: conn.message
                            modals.deviceAuth = null
                        }
                        else -> Unit
                    }
                }
                return@collect
            }
            McpCheckChange.fromEvent(obj)?.let { change ->
                mcpChecks = mcpChecks + (change.serverId to change.check)
                return@collect
            }
            McpToolsChange.fromEvent(obj)?.let { change ->
                val nextChanges = change.changes
                mcpToolChanges = if (nextChanges == null) {
                    mcpToolChanges - change.serverId
                } else {
                    mcpToolChanges + (change.serverId to nextChanges)
                }
                return@collect
            }
            if (obj.str("type") == "plugins.changed") {
                installedPlugins = runCatching { activeHost.client.plugins() }.getOrDefault(installedPlugins)
            }
        }
    }

    // Device-code polling fallback for Installed reconnect
    LaunchedEffect(modals.deviceAuth?.device?.loginId) {
        val active = modals.deviceAuth ?: return@LaunchedEffect
        while (isActive) {
            delay(2500L)
            val refreshed = runCatching { activeHost.client.marketConnections() }.getOrNull() ?: continue
            connections = refreshed
            if (refreshed[active.serverId] is MarketConnection.Connected) {
                modals.deviceAuth = null
                app.showToast(KettuStrings.tf("%@ connected", active.title))
                break
            }
        }
    }

    fun startOAuthConnect(serverId: String, title: String) {
        val srv = settings.mcp.firstOrNull { it.id == serverId }
        val agentsText = srv?.let { formatAgentScopeSummary(it.agents, agentNames) }
            ?: KettuStrings.t("All your agents")
        val domain = extractOAuthDisplayDomain(serverUrl = srv?.spec?.url, fallback = title)
        // 浏览器 OAuth 需在主机打开回调，先展示统一确认弹窗（主按钮“在 <电脑> 上继续”）
        if (srv?.spec?.oauthFlow == "browser") {
            modals.installFlowStage = McpInstallFlowStage.ConfirmSignIn(
                serverId = serverId,
                title = title,
                domain = domain,
                agentSummary = agentsText,
                isExpired = connections[serverId] is MarketConnection.NeedsReconnect,
            )
            return
        }
        scope.launch {
            runCatching { activeHost.client.marketConnect(serverId, openOnHost = true) }
                .onSuccess { start ->
                    when (start) {
                        is ConnectStart.Device -> modals.deviceAuth = DeviceAuthSession(serverId = serverId, title = title, device = start)
                        is ConnectStart.Browser -> {
                            modals.installFlowStage = McpInstallFlowStage.WaitingBrowser(
                                serverId = serverId,
                                title = title,
                                loginId = start.loginId,
                                authUrl = start.url,
                                domain = extractOAuthDisplayDomain(
                                    authUrl = start.url,
                                    serverUrl = srv?.spec?.url,
                                    fallback = title,
                                ),
                                agentSummary = agentsText,
                                openedOnHost = start.openedOnHost,
                                isInstallFlow = false,
                            )
                        }
                        is ConnectStart.Open -> {
                            connections = runCatching { activeHost.client.marketConnections() }.getOrDefault(connections)
                            app.showToast(KettuStrings.tf("%@ connected", title))
                        }
                    }
                }
                .onFailure { error = it.message ?: KettuStrings.t("Could not start sign-in") }
        }
    }

    fun openDiscoverEntry(entry: DiscoverEntry) {
        when (val payload = entry.payload) {
            is DiscoverPayload.RegistryServer -> MarketRouteCache.putServer(activeHost.id, payload.server)
            is DiscoverPayload.CatalogSkillPayload -> MarketRouteCache.putSkill(activeHost.id, payload.skill)
            is DiscoverPayload.Community -> MarketRouteCache.putCommunity(activeHost.id, payload.item)
        }
        onNavigate(AppRoute.MarketItem(activeHost.id, entry.itemKind, entry.itemId))
    }

    fun quickInstallEntry(entry: DiscoverEntry) {
        when (val payload = entry.payload) {
            is DiscoverPayload.CatalogSkillPayload -> {
                val sk = payload.skill
                installingKeys = installingKeys + entry.key
                error = null
                scope.launch {
                    runCatching {
                        activeHost.client.addSkill(SkillSource.Catalog(sk.id))
                        settings = runCatching { activeHost.client.marketplace() }.getOrDefault(settings)
                        modals.snackbarState = KettuStrings.tf("%@ is installed · all your agents can use it", entry.title) to {
                            modals.skillAgentsTargetId = sk.id
                        }
                    }.onFailure { error = it.message ?: KettuStrings.t("Could not install skill") }
                    installingKeys = installingKeys - entry.key
                }
            }
            is DiscoverPayload.RegistryServer -> {
                val srv = payload.server
                modals.installFlowStage = McpInstallFlowStage.Configure(
                    serverId = srv.id,
                    title = srv.shownTitle(locale),
                    source = "registry",
                    version = srv.version.ifBlank { null },
                    spec = srv.spec,
                    website = srv.website,
                )
            }
            is DiscoverPayload.Community -> {
                val ci = payload.item
                when (ci.kind) {
                    "skill" -> {
                        installingKeys = installingKeys + entry.key
                        error = null
                        scope.launch {
                            runCatching {
                                activeHost.client.addSkill(SkillSource.Kettu(ci.id))
                                settings = runCatching { activeHost.client.marketplace() }.getOrDefault(settings)
                                val keptId = CommunityIds.kept(ci.id)
                                modals.snackbarState = KettuStrings.tf("%@ is installed · all your agents can use it", entry.title) to {
                                    modals.skillAgentsTargetId = keptId
                                }
                            }.onFailure { error = it.message ?: KettuStrings.t("Could not install skill") }
                            installingKeys = installingKeys - entry.key
                        }
                    }
                    "workflow" -> {
                        installingKeys = installingKeys + entry.key
                        error = null
                        scope.launch {
                            runCatching {
                                val addedWf = activeHost.client.addCommunityWorkflow(ci.id, approve = true)
                                workflowList = runCatching { activeHost.client.workflows() }.getOrDefault(workflowList)
                                modals.snackbarState = KettuStrings.tf("%@ is installed · all your agents can use it", addedWf.name) to {
                                    onNavigate(AppRoute.WorkflowDetail(activeHost.id, addedWf.id))
                                }
                            }.onFailure { error = it.message ?: KettuStrings.t("Could not install workflow") }
                            installingKeys = installingKeys - entry.key
                        }
                    }
                    "agent-plugin", "plugin" -> {
                        installingKeys = installingKeys + entry.key
                        error = null
                        scope.launch {
                            runCatching {
                                val plan = activeHost.client.inspectPlugin(PluginSource.Kettu(ci.id))
                                modals.pluginPlan = plan
                            }.onFailure { error = it.message ?: KettuStrings.t("Could not prepare plugin") }
                            installingKeys = installingKeys - entry.key
                        }
                    }
                    "mcp-server" -> {
                        installingKeys = installingKeys + entry.key
                        error = null
                        scope.launch {
                            runCatching {
                                val detail = activeHost.client.communityListing(ci.id) as? CommunityListing.Listed
                                when {
                                    detail?.bundle != null -> {
                                        val plan = activeHost.client.bundlePrepare(ci.id)
                                        modals.bundlePlan = ci to plan
                                    }
                                    detail?.server != null -> {
                                        val srv = detail.server!!
                                        modals.installFlowStage = McpInstallFlowStage.Configure(
                                            serverId = CommunityIds.kept(ci.id),
                                            title = entry.title,
                                            source = "kettu",
                                            version = detail.listing.version.ifBlank { null },
                                            spec = srv.spec,
                                            website = srv.website,
                                        )
                                    }
                                    else -> openDiscoverEntry(entry)
                                }
                            }.onFailure { error = it.message ?: KettuStrings.t("Could not prepare server") }
                            installingKeys = installingKeys - entry.key
                        }
                    }
                    else -> openDiscoverEntry(entry)
                }
            }
        }
    }

    val attentionRows = remember(
        locale,
        installedPlugins,
        settings.mcp,
        connections,
        mcpToolChanges,
        mcpTerminalRows,
        workflowList,
        agentNames,
    ) {
        buildInstalledAttentionRows(
            locale = locale,
            plugins = installedPlugins,
            servers = settings.mcp,
            connections = connections,
            toolChanges = mcpToolChanges,
            terminalRows = mcpTerminalRows,
            workflows = workflowList,
            agentNames = agentNames,
        )
    }

    val updateCandidates = remember(
        installedPlugins,
        settings.skills,
        skillUpdates,
        communityInstalledState,
        workflowList,
    ) {
        buildInstalledUpdates(
            plugins = installedPlugins,
            skills = settings.skills,
            skillUpdates = skillUpdates,
            communityInstalled = communityInstalledState,
            workflows = workflowList,
        )
    }

    val externalCandidates = remember(mcpDiscovery, skillsCatalog, settings, agentNames) {
        buildExternalImportCandidates(
            discovery = mcpDiscovery,
            skillsCatalog = skillsCatalog,
            settings = settings,
            agentNames = agentNames,
        )
    }

    val starterEntries = remember(locale, catalog, skillsCatalog, communityItems, communityInstalledState, settings, installedPlugins, workflowList) {
        buildDiscoverHomeSections(
            locale = locale,
            catalog = catalog,
            skillsCatalog = skillsCatalog,
            communityItems = communityItems,
            communityInstalled = communityInstalledState,
            settings = settings,
            installedPlugins = installedPlugins,
            workflows = workflowList,
        ).flatMap { it.previewItems }.distinctBy { it.key }.take(3)
    }

    val installedLabel = if (attentionRows.isNotEmpty()) {
        "${KettuStrings.t("Installed")} (${attentionRows.size})"
    } else {
        KettuStrings.t("Installed")
    }

    val phoneProfile = accountStatus.accountOrNull?.profile
    val hostMarketAccount = published?.account
    val isSignedInForYou = phoneProfile != null || hostMarketAccount != null
    val avatarDisplayName = phoneProfile?.displayName
        ?: hostMarketAccount?.name?.takeIf { it.isNotBlank() }
        ?: hostMarketAccount?.email
    val yourPageAttentionCount = remember(published) { countYourPageAttention(published) }
    val context = LocalContext.current
    val density = LocalDensity.current
    val animationsEnabled = remember(context) { isSystemAnimationEnabled(context) }
    val listState = rememberLazyListState()
    val spaceReveal = remember { Animatable(1f) }
    var previousSpace by remember(activeHost.id) { mutableStateOf(selectedTab) }

    // 跨空间切换时立即归顶并播放 200ms 微模糊上浮过渡；首次挂载与关闭系统动效时保持静止。
    LaunchedEffect(selectedTab, activeHost.id, animationsEnabled) {
        if (previousSpace == selectedTab) return@LaunchedEffect
        previousSpace = selectedTab
        listState.scrollToItem(0)
        if (!animationsEnabled) {
            spaceReveal.snapTo(1f)
            return@LaunchedEffect
        }
        spaceReveal.snapTo(0f)
        spaceReveal.animateTo(
            targetValue = 1f,
            animationSpec = tween(
                durationMillis = 200,
                easing = CubicBezierEasing(0.22f, 1f, 0.36f, 1f),
            ),
        )
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            MarketTopBar(
                title = KettuStrings.t("Marketplace"),
                onBack = onBack,
                alignTitleStart = true,
                showDivider = false,
                hostSwitcher = {
                    MarketHostSwitchCapsule(
                        host = activeHost,
                        onClick = { modals.showHostPicker = true },
                    )
                },
                trailing = {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        AnimatedVisibility(
                            visible = selectedTab == MarketTabKind.Installed,
                            enter = fadeIn(tween(if (animationsEnabled) 180 else 0)) +
                                expandHorizontally(
                                    animationSpec = tween(if (animationsEnabled) 180 else 0),
                                    expandFrom = Alignment.End,
                                ),
                            exit = fadeOut(tween(if (animationsEnabled) 140 else 0)) +
                                shrinkHorizontally(
                                    animationSpec = tween(if (animationsEnabled) 140 else 0),
                                    shrinkTowards = Alignment.End,
                                ),
                        ) {
                            MarketplaceTopAddMenu(
                                expanded = modals.showAddMenu,
                                onExpandedChange = { modals.showAddMenu = it },
                                hostName = hostUi.name,
                                externalCandidates = externalCandidates,
                                onAddMcp = { modals.addSheetMode = "mcp" },
                                onAddGitHub = { modals.addSheetMode = "skill" },
                                onAddFolder = { modals.showFolderAddSheet = true },
                                onImportAgents = { modals.showImportAgentsSheet = true },
                            )
                        }
                        MarketAvatarButton(
                            signedIn = isSignedInForYou,
                            displayName = avatarDisplayName,
                            avatarUrl = phoneProfile?.avatarUrl,
                            showDot = yourPageAttentionCount > 0,
                            onClick = { onNavigate(AppRoute.MarketYou(activeHost.id)) },
                        )
                    }
                },
            )

            // 顶部分段固定条：仅保留发现 / 已安装两段
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.app)
                    .padding(horizontal = 14.dp, vertical = 10.dp),
            ) {
                KettuSegmentedControl(
                    options = listOf(
                        MarketTabKind.Discover to KettuStrings.t("Discover"),
                        MarketTabKind.Installed to installedLabel,
                    ),
                    selected = selectedTab,
                    onSelect = { selectedTab = it },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

            PullToRefreshBox(
                isRefreshing = refreshing,
                onRefresh = { scope.launch { reloadCore(refreshRemote = true) } },
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        val progress = spaceReveal.value
                        alpha = progress
                        translationY = with(density) { (1f - progress) * 4.dp.toPx() }
                        renderEffect = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && progress < 0.999f) {
                            val blurPx = with(density) { ((1f - progress) * 2.dp.toPx()).coerceAtLeast(0.5f) }
                            RenderEffect.createBlurEffect(blurPx, blurPx, Shader.TileMode.CLAMP).asComposeRenderEffect()
                        } else {
                            null
                        }
                    },
            ) {
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 84.dp),
                    verticalArrangement = Arrangement.spacedBy(18.dp),
                ) {
                    if (!error.isNullOrBlank()) {
                        item(key = "market_error_banner") { MarketBanner(text = error!!, tone = "danger") }
                    }

                    when (selectedTab) {
                        MarketTabKind.Discover -> {
                            discoverSectionItems(
                                locale = locale,
                                searchQuery = searchQuery,
                                onSearchQueryChange = { searchQuery = it },
                                kindFilter = discoverFilter,
                                onKindFilterChange = { discoverFilter = it },
                                expandedSection = expandedDiscoverSection,
                                onExpandSection = { expandedDiscoverSection = it },
                                installingKeys = installingKeys,
                                loading = loading,
                                catalog = catalog,
                                searchResults = searchResults,
                                skillsCatalog = skillsCatalog,
                                community = community,
                                communityItems = communityItems,
                                communityNext = communityNext,
                                loadingMoreCommunity = loadingMoreCommunity,
                                communityInstalled = communityInstalledState,
                                settings = settings,
                                installedPlugins = installedPlugins,
                                workflows = workflowList,
                                onOpenEntry = { openDiscoverEntry(it) },
                                onQuickInstallEntry = { quickInstallEntry(it) },
                                onAddManually = { modals.addSheetMode = "mcp" },
                                onLoadMoreCommunity = {
                                    val cursor = communityNext ?: return@discoverSectionItems
                                    loadingMoreCommunity = true
                                    scope.launch {
                                        runCatching {
                                            activeHost.client.marketCommunity(
                                                query = searchQuery.trim().ifBlank { null },
                                                kind = kindQueryParam(discoverFilter),
                                                cursor = cursor,
                                            )
                                        }.onSuccess { more ->
                                            communityItems = (communityItems + more.items).distinctBy { it.id }
                                            communityNext = more.next
                                            more.items.forEach { MarketRouteCache.putCommunity(activeHost.id, it) }
                                        }.onFailure { error = it.message }
                                        loadingMoreCommunity = false
                                    }
                                },
                                onRetryCatalog = { scope.launch { reloadCore(refreshRemote = true) } },
                            )
                        }

                        MarketTabKind.Installed -> {
                            installedSectionItems(
                                locale = locale,
                                hostName = hostUi.name,
                                agentNames = agentNames,
                                selectedFilter = installedFilter,
                                onSelectFilter = { installedFilter = it },
                                attentionRows = attentionRows,
                                updates = updateCandidates,
                                updatingAll = updatingAll,
                                externalCandidates = externalCandidates,
                                installedPlugins = installedPlugins,
                                ownPlugins = ownPlugins,
                                settings = settings,
                                connections = connections,
                                mcpStatus = mcpStatus,
                                mcpChecks = mcpChecks,
                                mcpInsights = mcpInsights,
                                mcpToolChanges = mcpToolChanges,
                                skillsCatalog = skillsCatalog,
                                builtInSkills = builtInSkills,
                                communityInstalled = communityInstalledState,
                                workflows = workflowList,
                                starterEntries = starterEntries,
                                installingKeys = installingKeys,
                                onHandleAttention = { row ->
                                    when (val act = row.action) {
                                        is InstalledAttentionAction.SignInMcp -> {
                                            startOAuthConnect(act.server.id, act.server.title.ifBlank { act.server.name })
                                        }
                                        is InstalledAttentionAction.ReviewMcpTools -> {
                                            onNavigate(AppRoute.McpServerDetail(activeHost.id, act.server.id))
                                        }
                                        is InstalledAttentionAction.OpenPlugin -> {
                                            onNavigate(AppRoute.PluginHome(activeHost.id, act.plugin.id))
                                        }
                                        is InstalledAttentionAction.OpenWorkflow -> {
                                            onNavigate(AppRoute.WorkflowDetail(activeHost.id, act.workflow.id))
                                        }
                                        is InstalledAttentionAction.ResolveTerminalDrift -> {
                                            modals.terminalSheetAction = TerminalSheetAction.ResolveDrift(act.row)
                                        }
                                    }
                                },
                                onUpdateAll = {
                                    if (updatingAll || updateCandidates.isEmpty()) return@installedSectionItems
                                    updatingAll = true
                                    error = null
                                    scope.launch {
                                        var updatedCount = 0
                                        runCatching {
                                            for (cand in updateCandidates) {
                                                when (cand) {
                                                    is InstalledUpdateCandidate.PluginUpdate -> {
                                                        activeHost.client.applyPluginUpdate(cand.plugin.id)
                                                        updatedCount++
                                                    }
                                                    is InstalledUpdateCandidate.SkillUpdate -> {
                                                        val sk = cand.skill
                                                        val listingId = CommunityIds.listingOf(sk.id)
                                                        val src = when {
                                                            listingId != null -> SkillSource.Kettu(listingId)
                                                            sk.source == "catalog" -> SkillSource.Catalog(sk.id)
                                                            sk.source == "github" && sk.origin.isNotBlank() -> SkillSource.GitHub(sk.origin)
                                                            else -> null
                                                        }
                                                        if (src != null) {
                                                            activeHost.client.addSkill(src)
                                                            updatedCount++
                                                        }
                                                    }
                                                    is InstalledUpdateCandidate.CommunityWorkflowUpdate -> {
                                                        activeHost.client.addCommunityWorkflow(cand.listingId, approve = true)
                                                        updatedCount++
                                                    }
                                                }
                                            }
                                        }.onFailure { err ->
                                            error = err.message ?: KettuStrings.t("Some updates failed")
                                        }
                                        updatingAll = false
                                        if (updatedCount > 0) {
                                            app.showToast(KettuStrings.tf("Updated %lld items", updatedCount))
                                            reloadCore(refreshRemote = true)
                                        }
                                    }
                                },
                                onOpenImportAgents = { modals.showImportAgentsSheet = true },
                                onBrowseDiscover = { selectedTab = MarketTabKind.Discover },
                                onOpenStarterItem = { openDiscoverEntry(it) },
                                onInstallStarter = { quickInstallEntry(it) },
                                onTogglePlugin = { plugin, on ->
                                    scope.launch {
                                        runCatching {
                                            val updated = activeHost.client.setPluginEnabled(plugin.id, on)
                                            installedPlugins = installedPlugins.map { if (it.id == updated.id) updated else it }
                                        }.onFailure { error = it.message }
                                    }
                                },
                                onOpenPluginHome = { plugin -> onNavigate(AppRoute.PluginHome(activeHost.id, plugin.id)) },
                                onToggleSkill = { sk, on ->
                                    val next = settings.skills.map { if (it.id == sk.id) it.copy(on = on) else it }
                                    scope.launch {
                                        runCatching { settings = activeHost.client.setMarketSkills(next) }
                                            .onFailure { error = it.message }
                                    }
                                },
                                onOpenSkillDetail = { sk -> onNavigate(AppRoute.MarketSkillDetail(activeHost.id, sk.id)) },
                                onToggleServer = { srv, on ->
                                    val updatedSrv = srv.copy(on = on)
                                    scope.launch {
                                        runCatching {
                                            settings = activeHost.client.editMarketServers(put = listOf(updatedSrv), kept = settings.mcp)
                                        }.onFailure { error = it.message }
                                    }
                                },
                                onOpenServerDetail = { srv -> onNavigate(AppRoute.McpServerDetail(activeHost.id, srv.id)) },
                                onToggleWorkflow = { wf, on ->
                                    scope.launch {
                                        runCatching {
                                            val updated = activeHost.client.setWorkflowEnabled(wf.id, on)
                                            workflowList = workflowList.map { if (it.id == updated.id) updated else it }
                                        }.onFailure { error = it.message }
                                    }
                                },
                                onOpenWorkflowDetail = { wf -> onNavigate(AppRoute.WorkflowDetail(activeHost.id, wf.id)) },
                                onOpenBuiltin = { onNavigate(AppRoute.MarketBuiltin(activeHost.id)) },
                            )
                        }
                    }
                }
            }
        }

        // Bottom Snackbar after one-tap Skill/Workflow install
        modals.snackbarState?.let { (msg, onAction) ->
            MarketSnackbarBar(
                message = msg,
                actionLabel = if (onAction != null) KettuStrings.t("Change") else null,
                onAction = {
                    val act = onAction
                    modals.snackbarState = null
                    act?.invoke()
                },
                modifier = Modifier.align(Alignment.BottomCenter),
            )
        }
    }

    MarketplaceModalHost(
        app = app,
        hosts = appState.hosts,
        activeHost = activeHost,
        hostName = hostUi.name,
        agentNames = agentNames,
        settings = settings,
        connections = connections,
        externalCandidates = externalCandidates,
        modals = modals,
        onSwitchHost = { activeHostId = it.id },
        onSettingsUpdated = { settings = it },
        onPluginInstalled = { installed ->
            installedPlugins = installedPlugins.filterNot { it.id == installed.id } + installed
        },
        onReloadCore = { scope.launch { reloadCore() } },
        onReloadMcp = { scope.launch { reloadMcpManaged() } },
        onError = { error = it },
        onNavigate = onNavigate,
    )
}

@Composable
private fun MarketplaceTopAddMenu(
    expanded: Boolean,
    onExpandedChange: (Boolean) -> Unit,
    hostName: String,
    externalCandidates: List<ExternalImportCandidate>,
    onAddMcp: () -> Unit,
    onAddGitHub: () -> Unit,
    onAddFolder: () -> Unit,
    onImportAgents: () -> Unit,
) {
    val colors = Palette.colors
    Box {
        MarketIconButton(
            icon = KettuIcon.Plus,
            onClick = { onExpandedChange(true) },
        )
        DropdownMenu(
            expanded = expanded,
            onDismissRequest = { onExpandedChange(false) },
            containerColor = colors.card,
        ) {
            DropdownMenuItem(
                leadingIcon = { KettuIconView(icon = KettuIcon.Link, size = 18.dp, tint = colors.ink2) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                        Text(text = KettuStrings.t("An MCP server"), style = KettuType.rowTitle, color = colors.ink)
                        Text(
                            text = KettuStrings.tf("A URL, or a command on %@", hostName),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                },
                onClick = {
                    onExpandedChange(false)
                    onAddMcp()
                },
            )
            DropdownMenuItem(
                leadingIcon = { KettuIconView(icon = KettuIcon.Github, size = 18.dp, tint = colors.ink2) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                        Text(text = KettuStrings.t("From a GitHub repository"), style = KettuType.rowTitle, color = colors.ink)
                        Text(
                            text = KettuStrings.t("Skills or a plugin, by its link"),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                },
                onClick = {
                    onExpandedChange(false)
                    onAddGitHub()
                },
            )
            DropdownMenuItem(
                leadingIcon = { KettuIconView(icon = KettuIcon.Folder, size = 18.dp, tint = colors.ink2) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                        Text(
                            text = KettuStrings.tf("From a folder on %@", hostName),
                            style = KettuType.rowTitle,
                            color = colors.ink,
                        )
                        Text(
                            text = KettuStrings.t("A skill, plugin, workflow or .mcpb file"),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                },
                onClick = {
                    onExpandedChange(false)
                    onAddFolder()
                },
            )
            HorizontalDivider(color = colors.lineSubtle)
            DropdownMenuItem(
                leadingIcon = { KettuIconView(icon = KettuIcon.Search, size = 18.dp, tint = colors.ink2) },
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                        Text(
                            text = KettuStrings.t("Import what your agents set up"),
                            style = KettuType.rowTitle,
                            color = colors.ink,
                        )
                        val foundSub = if (externalCandidates.isNotEmpty()) {
                            KettuStrings.tf(
                                "%lld found in %@",
                                externalCandidates.size,
                                formatExternalAgentsSummary(externalCandidates),
                            )
                        } else {
                            KettuStrings.t("Check your agents' configs")
                        }
                        Text(text = foundSub, style = KettuType.tag, color = colors.ink3)
                    }
                },
                onClick = {
                    onExpandedChange(false)
                    onImportAgents()
                },
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MarketplaceModalHost(
    app: AppModel,
    hosts: List<HostModel>,
    activeHost: HostModel,
    hostName: String,
    agentNames: Map<String, String>,
    settings: MarketSettings,
    connections: Map<String, MarketConnection>,
    externalCandidates: List<ExternalImportCandidate>,
    modals: MarketplaceModalState,
    onSwitchHost: (HostModel) -> Unit,
    onSettingsUpdated: (MarketSettings) -> Unit,
    onPluginInstalled: (InstalledKettuPlugin) -> Unit,
    onReloadCore: () -> Unit,
    onReloadMcp: () -> Unit,
    onError: (String?) -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current

    if (modals.showHostPicker) {
        MarketHostSwitchSheet(
            hosts = hosts,
            selectedHostId = activeHost.id,
            onSelect = onSwitchHost,
            onDismiss = { modals.showHostPicker = false },
        )
    }

    modals.installFlowStage?.let { stage ->
        MarketMcpInstallFlowSheet(
            app = app,
            hosts = hosts,
            activeHost = activeHost,
            onSwitchHost = onSwitchHost,
            stage = stage,
            currentServers = settings.mcp,
            onStageChange = { modals.installFlowStage = it },
            onSettingsUpdated = onSettingsUpdated,
            onDismiss = {
                modals.installFlowStage = null
                onReloadMcp()
            },
            onTryInNewSession = { prompt ->
                modals.installFlowStage = null
                onNavigate(AppRoute.NewSession(NewSessionTarget(hostId = activeHost.id, draft = prompt)))
            },
        )
    }

    modals.skillAgentsTargetId?.let { skId ->
        val currentSkill = settings.skills.firstOrNull { it.id == skId }
        if (currentSkill != null) {
            SkillAgentsChoiceSheet(
                host = activeHost,
                skillName = currentSkill.name,
                currentAgents = currentSkill.agents,
                onDismiss = { modals.skillAgentsTargetId = null },
                onSave = { nextAgents ->
                    modals.skillAgentsTargetId = null
                    scope.launch {
                        runCatching {
                            val updatedList = settings.skills.map {
                                if (it.id == skId) it.copy(agents = nextAgents) else it
                            }
                            onSettingsUpdated(activeHost.client.setMarketSkills(updatedList))
                            app.showToast(KettuStrings.t("Saved"))
                        }.onFailure { onError(it.message) }
                    }
                },
            )
        }
    }

    modals.bundlePlan?.let { (ci, plan) ->
        BundleConfigSheet(
            host = activeHost,
            item = ci,
            plan = plan,
            currentServers = settings.mcp,
            onDismiss = {
                modals.bundlePlan = null
                plan.token?.let { t -> scope.launch { runCatching { activeHost.client.bundleCancel(t) } } }
            },
            onInstalled = { updated ->
                modals.bundlePlan = null
                onSettingsUpdated(updated)
                app.showToast(KettuStrings.tf("%@ installed", ci.name))
                onReloadCore()
            },
        )
    }

    modals.pluginPlan?.let { plan ->
        PluginInstallPlanSheet(
            host = activeHost,
            plan = plan,
            onDismiss = {
                modals.pluginPlan = null
                scope.launch { runCatching { activeHost.client.discardPlugin(plan.token) } }
            },
            onInstalled = { installed ->
                modals.pluginPlan = null
                onPluginInstalled(installed)
                app.showToast(KettuStrings.t("Plugin installed"))
                onReloadCore()
                onNavigate(AppRoute.PluginHome(activeHost.id, installed.id))
            },
        )
    }

    modals.deviceAuth?.let { auth ->
        DisposableEffect(auth.device.loginId) {
            onDispose {
                if (connections[auth.serverId] !is MarketConnection.Connected) {
                    scope.launch { runCatching { activeHost.client.cancelConnect(auth.device.loginId) } }
                }
            }
        }
        ModalBottomSheet(
            onDismissRequest = { modals.deviceAuth = null },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 20.dp, vertical = 12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                KettuIconView(icon = KettuIcon.Github, size = 32.dp, tint = colors.ink)
                Text(text = KettuStrings.tf("Connect %@", auth.title), style = KettuType.navTitle, color = colors.ink)
                Text(
                    text = KettuStrings.t("Copy this one-time code, open the verification page, and authorize Kettu."),
                    style = KettuType.facts,
                    color = colors.ink3,
                    textAlign = TextAlign.Center,
                )
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(14.dp))
                        .clickable {
                            clipboard.setText(AnnotatedString(auth.device.userCode))
                            app.showToast(KettuStrings.t("Device code copied"))
                        }
                        .padding(vertical = 18.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = auth.device.userCode,
                        style = KettuType.code.copy(fontSize = 28.sp, fontWeight = FontWeight.Bold, letterSpacing = 4.sp),
                        color = colors.ink,
                    )
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuButton(
                        text = KettuStrings.t("Copy code"),
                        icon = KettuIcon.Copy,
                        style = KettuButtonStyle.Subtle,
                        modifier = Modifier.weight(1f),
                        onClick = {
                            clipboard.setText(AnnotatedString(auth.device.userCode))
                            app.showToast(KettuStrings.t("Device code copied"))
                        },
                    )
                    KettuButton(
                        text = KettuStrings.t("Open verification"),
                        icon = KettuIcon.External,
                        modifier = Modifier.weight(1f),
                        onClick = {
                            clipboard.setText(AnnotatedString(auth.device.userCode))
                            modals.confirmUrl = auth.device.verificationUri
                        },
                    )
                }
                MarketInlineLoading(KettuStrings.t("Waiting for authorization…"))
                Spacer(Modifier.height(8.dp))
            }
        }
    }

    modals.addSheetMode?.let { mode ->
        AddMarketItemSheet(
            host = activeHost,
            defaultMode = mode,
            currentServers = settings.mcp,
            onDismiss = { modals.addSheetMode = null },
            onWorkflowAdded = { entry ->
                modals.addSheetMode = null
                app.showToast(KettuStrings.t("Workflow added"))
                onReloadCore()
                onNavigate(AppRoute.WorkflowDetail(activeHost.id, entry.id))
            },
            onSettingsUpdated = { updated ->
                modals.addSheetMode = null
                onSettingsUpdated(updated)
                app.showToast(KettuStrings.t("Added"))
                onReloadCore()
            },
            onMcpPreviewReady = { previewRows ->
                modals.addSheetMode = null
                modals.importSheetState = McpImportSheetState(rows = previewRows, isAddMode = true)
            },
            onInspectPlugin = { plan ->
                modals.addSheetMode = null
                modals.pluginPlan = plan
            },
        )
    }

    if (modals.showFolderAddSheet) {
        AddFromFolderSheet(
            app = app,
            host = activeHost,
            hostName = hostName,
            onSkillAdded = onReloadCore,
            onPluginPlanReady = { plan -> modals.pluginPlan = plan },
            onBundlePlanReady = { item, plan -> modals.bundlePlan = item to plan },
            onOpenWorkflowManual = { modals.addSheetMode = "workflow" },
            onDismiss = { modals.showFolderAddSheet = false },
        )
    }

    if (modals.showImportAgentsSheet) {
        ImportFromAgentsSheet(
            app = app,
            host = activeHost,
            candidates = externalCandidates,
            onImported = onReloadCore,
            onDismiss = { modals.showImportAgentsSheet = false },
        )
    }

    modals.importSheetState?.let { state ->
        McpImportSheet(
            app = app,
            host = activeHost,
            rows = state.rows,
            isAddMode = state.isAddMode,
            givenRowId = state.givenRowId,
            keptNames = settings.mcp.map { it.name },
            agentNames = agentNames,
            onDismiss = { modals.importSheetState = null },
            onCompleted = {
                modals.importSheetState = null
                onReloadCore()
            },
        )
    }

    modals.terminalSheetAction?.let { action ->
        McpTerminalActionSheet(
            app = app,
            host = activeHost,
            action = action,
            agentNames = agentNames,
            onDismiss = { modals.terminalSheetAction = null },
            onCompleted = {
                modals.terminalSheetAction = null
                onReloadMcp()
            },
        )
    }

    modals.confirmUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                modals.confirmUrl = null
                openMarketExternalUrl(context, url)
            },
            onDismiss = { modals.confirmUrl = null },
        )
    }
}
