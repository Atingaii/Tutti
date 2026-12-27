package cn.sparkon.tutti.ui.hosts

import androidx.activity.compose.BackHandler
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
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.failureWords
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import sh.kettu.kit.client.ProviderSaveOutcome
import sh.kettu.kit.client.ProviderSaveProblem
import sh.kettu.kit.client.ProviderSaves
import sh.kettu.kit.client.addModelEdit
import sh.kettu.kit.client.addressEdit
import sh.kettu.kit.client.createProvider
import sh.kettu.kit.client.discoverConfigProviders
import sh.kettu.kit.client.importConfigProvider
import sh.kettu.kit.client.listAllAgentProviders
import sh.kettu.kit.client.listProviders
import sh.kettu.kit.client.modelContextEdit
import sh.kettu.kit.client.modelEnabledEdit
import sh.kettu.kit.client.providerPresets
import sh.kettu.kit.client.providerSettingEdit
import sh.kettu.kit.client.rebasedAddress
import sh.kettu.kit.client.refreshProviderBalance
import sh.kettu.kit.client.removeModelEdit
import sh.kettu.kit.client.syncProviderModels
import sh.kettu.kit.client.testProvider
import sh.kettu.kit.model.AgentProviderRouting
import sh.kettu.kit.model.AgentProvidersConfig
import sh.kettu.kit.model.DiscoveredConfigProvider
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.ProviderAuthKind
import sh.kettu.kit.model.ProviderConnectionState
import sh.kettu.kit.model.ProviderCreateInput
import sh.kettu.kit.model.ProviderEndpointAssessment
import sh.kettu.kit.model.ProviderEndpoints
import sh.kettu.kit.model.ProviderFormat
import sh.kettu.kit.model.ProviderImportGuard
import sh.kettu.kit.model.ProviderImportInput
import sh.kettu.kit.model.ProviderImportLink
import sh.kettu.kit.model.ProviderModel
import sh.kettu.kit.model.ProviderModelSource
import sh.kettu.kit.model.ProviderPreset
import sh.kettu.kit.model.ProviderPresetCategory
import sh.kettu.kit.model.ProviderPresetsState
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.ProviderSyncApplyInput
import sh.kettu.kit.model.ProviderSyncModelsResult
import sh.kettu.kit.model.ProviderTestInput
import sh.kettu.kit.model.ProviderTestOutcome
import sh.kettu.kit.model.ProviderTestResult
import sh.kettu.kit.model.ProviderUpdatePatch
import sh.kettu.kit.model.ResolvedProviderImport

/**
 * Model Providers management screen for one computer (`g11-computers`).
 * A provider has its endpoints, key, balance and models, and the agents it is on for.
 *
 * Exported cleanly for Integration route wiring and also supports built-in detail sub-navigation
 * via [BackHandler] when [onOpenDetail] is omitted.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ModelProvidersScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onOpenDetail: ((String) -> Unit)? = null,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var selectedProviderId by remember(host.id) { mutableStateOf<String?>(null) }
    var providers by remember(host.id) { mutableStateOf<List<HostModelProvider>>(emptyList()) }
    var discovered by remember(host.id) { mutableStateOf<List<DiscoveredConfigProvider>>(emptyList()) }
    var presets by remember(host.id) { mutableStateOf<ProviderPresetsState?>(null) }
    /** What each agent uses; null until it was read. */
    var agentConfigs by remember(host.id) { mutableStateOf<Map<String, AgentProvidersConfig>?>(null) }
    var loading by remember(host.id) { mutableStateOf(true) }
    var importingId by remember(host.id) { mutableStateOf<String?>(null) }
    var error by remember(host.id) { mutableStateOf<String?>(null) }
    var showAddSheet by remember(host.id) { mutableStateOf(false) }
    var pendingImportDraft by remember(host.id) { mutableStateOf<ProviderImportLink?>(null) }
    val queuedImport by app.pendingProviderImport.collectAsState()

    LaunchedEffect(host.id, queuedImport) {
        val consumed = app.consumePendingProviderImport(host.id)
        if (consumed != null) {
            pendingImportDraft = consumed
            showAddSheet = true
        }
    }

    suspend fun reload() {
        loading = true
        error = null
        runCatchingActive {
            providers = host.client.listProviders()
            discovered = runCatchingActive { host.client.discoverConfigProviders() }.getOrDefault(emptyList())
            agentConfigs = runCatchingActive { host.client.listAllAgentProviders() }.getOrDefault(agentConfigs)
            if (presets == null) {
                presets = runCatchingActive { host.client.providerPresets(refresh = false) }.getOrNull()
            }
        }.onFailure { err ->
            error = failureWords(err, host.state.value.name)
        }
        loading = false
    }

    LaunchedEffect(host.id, hostUi.linkVisual) {
        if (host.isOnline) reload() else loading = false
    }

    // Internal detail screen navigation when Integration has not wired a dedicated route yet.
    val activeDetailId = selectedProviderId
    if (activeDetailId != null) {
        BackHandler { selectedProviderId = null }
        ModelProviderDetailScreen(
            app = app,
            host = host,
            providerId = activeDetailId,
            initialProvider = providers.firstOrNull { it.id == activeDetailId },
            agentConfigs = agentConfigs,
            onBack = {
                selectedProviderId = null
                scope.launch { reload() }
            },
            onNavigate = onNavigate,
        )
        return
    }

    val unimportedDiscovered = remember(discovered) {
        discovered.filter { it.matchedProviderId.isNullOrBlank() }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Model providers"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (loading && providers.isNotEmpty()) {
                        Box(modifier = Modifier.size(38.dp), contentAlignment = Alignment.Center) {
                            DotMatrix(size = 14.dp, color = colors.control)
                        }
                    } else {
                        HostTopBarIconButton(
                            icon = KettuIcon.Refresh,
                            enabled = host.isOnline && !loading,
                            onClick = { scope.launch { reload() } },
                            contentDescription = KettuStrings.t("Refresh"),
                        )
                    }
                    HostTopBarIconButton(
                        icon = KettuIcon.Plus,
                        enabled = host.isOnline,
                        onClick = { showAddSheet = true },
                        contentDescription = KettuStrings.t("Add provider"),
                    )
                }
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item { HostBanner(text = error!!, tone = "danger") }
            }

            if (loading && providers.isEmpty()) {
                item { HostLoadingCard(KettuStrings.t("Loading model providers…")) }
            } else {
                // Discovered config providers from local agent files
                if (unimportedDiscovered.isNotEmpty()) {
                    item(key = "discovered_providers") {
                        KettuSectionHeader(
                            title = KettuStrings.t("Found in agent configs"),
                            count = unimportedDiscovered.size,
                        )
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            unimportedDiscovered.forEachIndexed { idx, disc ->
                                if (idx > 0) HostCardDivider()
                                val importing = importingId == disc.id
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .size(32.dp)
                                            .clip(RoundedCornerShape(9.dp))
                                            .background(colors.subtle),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        AgentMark(agentId = disc.agentId, size = 18.dp)
                                    }
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        Text(
                                            text = disc.matchedPresetName ?: disc.effectiveHostLabel,
                                            style = KettuType.rowTitle,
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        val detail = buildList {
                                            add(disc.sourceFileName.ifBlank { disc.effectiveHarnessId })
                                            add(protocolLabel(disc.protocolKind))
                                            if (disc.keyFound && !disc.keyLast4.isNullOrBlank()) add("••••${disc.keyLast4}")
                                        }.joinToString(" · ")
                                        Text(
                                            text = detail,
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    if (importing) {
                                        DotMatrix(size = 14.dp, color = colors.control)
                                    } else {
                                        KettuButton(
                                            text = KettuStrings.t("Import"),
                                            style = KettuButtonStyle.Subtle,
                                            compact = true,
                                            onClick = {
                                                importingId = disc.id
                                                scope.launch {
                                                    runCatching {
                                                        host.client.importConfigProvider(
                                                            ProviderImportInput(
                                                                agentId = disc.agentId,
                                                                discoveredId = disc.id,
                                                                name = disc.matchedPresetName ?: disc.effectiveHostLabel,
                                                                bindAgent = false,
                                                            ),
                                                        )
                                                    }.onSuccess { res ->
                                                        app.showToast(KettuStrings.tf("Imported %@", res.provider.name))
                                                        reload()
                                                    }.onFailure { err ->
                                                        error = failureWords(err, host.state.value.name)
                                                    }
                                                    importingId = null
                                                }
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                // Configured providers list
                item(key = "configured_providers") {
                    KettuSectionHeader(
                        title = KettuStrings.t("Configured"),
                        count = providers.size,
                    )
                    Spacer(Modifier.height(4.dp))
                    if (providers.isEmpty()) {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(vertical = 10.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(46.dp)
                                        .clip(RoundedCornerShape(13.dp))
                                        .background(colors.subtle),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(icon = KettuIcon.Chip, size = 22.dp, tint = colors.ink2)
                                }
                                Text(
                                    text = KettuStrings.t("No model providers yet"),
                                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.t("Add API keys and endpoints once, then choose them on any agent's page."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                                Spacer(Modifier.height(2.dp))
                                KettuButton(
                                    text = KettuStrings.t("Add a provider"),
                                    icon = KettuIcon.Plus,
                                    enabled = host.isOnline,
                                    onClick = { showAddSheet = true },
                                )
                            }
                        }
                    } else {
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            providers.forEachIndexed { idx, provider ->
                                if (idx > 0) HostCardDivider()
                                ProviderListRow(
                                    provider = provider,
                                    usedByCount = hostUi.agentsTakingProviders.count { agent ->
                                        AgentProviderRouting.isOn(provider, agent.id, agentConfigs?.get(agent.id))
                                    },
                                    onClick = {
                                        if (onOpenDetail != null) onOpenDetail(provider.id)
                                        else selectedProviderId = provider.id
                                    },
                                )
                            }
                        }
                    }
                }

                item(key = "providers_footnote") {
                    Text(
                        text = KettuStrings.t("A provider supplies the address, key and models. Open one to choose the agents that use it."),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }
        }
    }

    if (showAddSheet) {
        AddModelProviderSheet(
            host = host,
            presetsState = presets,
            initialImport = pendingImportDraft,
            onRefreshPresets = {
                scope.launch {
                    runCatching { presets = host.client.providerPresets(refresh = true) }
                }
            },
            onCreated = { created, failure ->
                showAddSheet = false
                pendingImportDraft = null
                app.showToast(failure ?: KettuStrings.tf("Added %@", created.name))
                scope.launch { reload() }
                if (onOpenDetail != null) onOpenDetail(created.id)
                else selectedProviderId = created.id
            },
            onDismiss = {
                showAddSheet = false
                pendingImportDraft = null
            },
        )
    }
}

@Composable
private fun ProviderListRow(
    provider: HostModelProvider,
    usedByCount: Int,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val statusColor = when (provider.status.state) {
        ProviderConnectionState.CONNECTED -> colors.ok
        ProviderConnectionState.AUTH_ERROR, ProviderConnectionState.ERROR, ProviderConnectionState.UNREACHABLE -> colors.dangerStrong
        ProviderConnectionState.UNKNOWN -> colors.faint
    }
    val balanceLabel = ProviderFormat.balance(provider.balance)
    val subtitle = buildList {
        provider.endpoints.primaryHost?.let { add(it) }
        add(KettuStrings.tf("%lld models", provider.enabledModelsCount))
        if (usedByCount > 0) add(KettuStrings.tf("%lld agents", usedByCount))
    }.joinToString(" · ")

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(colors.subtle),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Chip, size = 18.dp, tint = colors.ink2)
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(2.dp)
                    .size(8.dp)
                    .clip(CircleShape)
                    .background(statusColor)
                    .border(1.dp, colors.card, CircleShape),
            )
        }
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    text = provider.name,
                    style = KettuType.rowTitle,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (!provider.key.set && provider.authKind != ProviderAuthKind.NONE && !provider.isLocal) {
                    KettuTag(
                        text = KettuStrings.t("No key"),
                        color = colors.warning,
                        background = colors.warningTint,
                    )
                }
            }
            Text(
                text = subtitle,
                style = KettuType.facts,
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (balanceLabel != null) {
            KettuTag(
                text = balanceLabel,
                color = colors.success,
                background = colors.successTint,
            )
        }
        KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
    }
}

/** Why a change to a provider was not saved, in words; null when it was. */
private fun providerSaveFailure(outcome: ProviderSaveOutcome, model: String, provider: String, computer: String): String? {
    val reason = outcome.error?.let { failureWords(it, computer) }.orEmpty()
    return when (outcome.problem) {
        null -> null
        ProviderSaveProblem.UNREAD -> KettuStrings.tf(
            "Nothing was saved, because the provider couldn't be read from the computer: %@",
            reason,
        )
        ProviderSaveProblem.FAILED -> KettuStrings.tf("Couldn't save the change: %@", reason)
        ProviderSaveProblem.MODEL_GONE ->
            KettuStrings.tf("Nothing was saved. %@ is no longer on this provider.", model)
        ProviderSaveProblem.MODEL_EXISTS -> KettuStrings.tf("Nothing was added. %@ is already on this provider.", model)
        ProviderSaveProblem.PROVIDER_GONE ->
            KettuStrings.tf("Nothing was saved. %@ is no longer on this computer.", provider)
    }
}

/**
 * Detail & configuration screen for a single model provider, with the agents it is on for.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ModelProviderDetailScreen(
    app: AppModel,
    host: HostModel,
    providerId: String,
    initialProvider: HostModelProvider? = null,
    agentConfigs: Map<String, AgentProvidersConfig>? = null,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var provider by remember(providerId) { mutableStateOf(initialProvider) }
    var bindingsMap by remember(providerId) { mutableStateOf(agentConfigs) }
    var loading by remember(providerId) { mutableStateOf(initialProvider == null) }
    var saves by remember(providerId) { mutableIntStateOf(0) }
    val busy = saves > 0
    var saveFailure by remember(providerId) { mutableStateOf<String?>(null) }
    // Switches turned here that the computer has not answered yet.
    var switched by remember(providerId) { mutableStateOf<Map<String, Boolean>>(emptyMap()) }
    var testing by remember(providerId) { mutableStateOf(false) }
    var refreshingBalance by remember(providerId) { mutableStateOf(false) }
    var syncingModels by remember(providerId) { mutableStateOf(false) }
    var testResult by remember(providerId) { mutableStateOf<ProviderTestResult?>(null) }
    var syncPreview by remember(providerId) { mutableStateOf<ProviderSyncModelsResult?>(null) }
    var error by remember(providerId) { mutableStateOf<String?>(null) }

    // Inline editors & dialogs
    var showRenameDialog by remember { mutableStateOf(false) }
    var renameDraft by remember { mutableStateOf("") }
    var showKeySheet by remember { mutableStateOf(false) }
    var keyDraft by remember { mutableStateOf("") }
    var confirmClearKey by remember { mutableStateOf(false) }
    var confirmRemove by remember { mutableStateOf(false) }
    var showAddModelDialog by remember { mutableStateOf(false) }
    var newModelIdDraft by remember { mutableStateOf("") }
    var newModelNameDraft by remember { mutableStateOf("") }
    var newModelCtxDraft by remember { mutableStateOf("128000") }
    var editingModelContext by remember { mutableStateOf<ProviderModel?>(null) }
    var modelSearch by remember { mutableStateOf("") }

    // Endpoint drafts
    var anthropicDraft by remember(providerId) { mutableStateOf(initialProvider?.endpoints?.anthropic.orEmpty()) }
    var chatDraft by remember(providerId) { mutableStateOf(initialProvider?.endpoints?.chat.orEmpty()) }
    var responsesDraft by remember(providerId) { mutableStateOf(initialProvider?.endpoints?.responses.orEmpty()) }

    /** Shows what the computer has now. An address being typed stays, unless it is what [saved] was sent for. */
    fun show(next: HostModelProvider?, saved: ProviderEndpoints? = null) {
        val shown = saved ?: provider?.endpoints
        provider = next
        if (next == null) return
        anthropicDraft = rebasedAddress(anthropicDraft, shown?.anthropic, next.endpoints.anthropic)
        chatDraft = rebasedAddress(chatDraft, shown?.chat, next.endpoints.chat)
        responsesDraft = rebasedAddress(responsesDraft, shown?.responses, next.endpoints.responses)
    }

    suspend fun reload() {
        loading = provider == null
        try {
            show(host.providerSaves.read(providerId))
            bindingsMap = runCatching { host.client.listAllAgentProviders() }.getOrDefault(bindingsMap)
            error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = failureWords(e, host.state.value.name)
        }
        loading = false
    }

    /** Makes one change and shows how it went; [model] is the model it is about. */
    fun save(
        done: String? = null,
        model: String = "",
        addresses: ProviderEndpoints? = null,
        after: () -> Unit = {},
        change: suspend ProviderSaves.() -> ProviderSaveOutcome,
    ) {
        val name = provider?.name ?: providerId
        saves += 1
        saveFailure = null
        scope.launch {
            try {
                val outcome = host.providerSaves.change()
                val gone = outcome.problem == ProviderSaveProblem.PROVIDER_GONE
                if (gone) show(null) else outcome.provider?.let { show(it, addresses.takeIf { outcome.problem == null }) }
                saveFailure = providerSaveFailure(outcome, model = model, provider = name, computer = host.state.value.name)
                if (outcome.problem == null && done != null) app.showToast(done)
            } finally {
                saves -= 1
                after()
            }
        }
    }

    // The host's list is read again whenever the computer says its providers changed.
    LaunchedEffect(host.id, providerId, hostUi.providers, hostUi.agentProviders, hostUi.connectionEpoch) { reload() }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = provider?.name ?: KettuStrings.t("Provider"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Edit,
                    enabled = provider != null && !busy,
                    onClick = {
                        renameDraft = provider?.name.orEmpty()
                        showRenameDialog = true
                    },
                    contentDescription = KettuStrings.t("Rename"),
                )
            },
        )

        // Above the list, so that it is seen wherever the list is scrolled to.
        saveFailure?.let {
            HostBanner(
                text = it,
                tone = "danger",
                onDismiss = { saveFailure = null },
                modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp),
            )
        }

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item { HostBanner(text = error!!, tone = "danger") }
            }

            if (loading && provider == null) {
                item { HostLoadingCard(KettuStrings.t("Loading provider…")) }
            } else if (provider == null) {
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Text(
                            text = KettuStrings.t("This model provider was removed."),
                            style = KettuType.body,
                            color = colors.ink3,
                        )
                    }
                }
            } else {
                val p = provider!!

                // Hero & Test connection
                item(key = "prov_hero") {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(44.dp)
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(colors.subtle),
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.Chip, size = 22.dp, tint = colors.ink)
                            }
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(text = p.name, style = KettuType.navTitle, color = colors.ink)
                                val statusLine = buildList {
                                    add(connectionStateLabel(p.status.state))
                                    p.status.latencyMs?.let { add("$it ms") }
                                    p.endpoints.primaryHost?.let { add(it) }
                                }.joinToString(" · ")
                                Text(text = statusLine, style = KettuType.facts, color = colors.ink3)
                            }
                        }

                        Spacer(Modifier.height(12.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            KettuButton(
                                text = if (testing) KettuStrings.t("Testing…") else KettuStrings.t("Test connection"),
                                icon = if (testing) null else KettuIcon.Test,
                                style = KettuButtonStyle.Primary,
                                enabled = !testing && !busy,
                                modifier = Modifier.weight(1f),
                                onClick = {
                                    testing = true
                                    error = null
                                    scope.launch {
                                        runCatching {
                                            host.client.testProvider(ProviderTestInput(providerId = p.id))
                                        }.onSuccess { res ->
                                            testResult = res
                                            reload()
                                        }.onFailure { err ->
                                            error = failureWords(err, host.state.value.name)
                                        }
                                        testing = false
                                    }
                                },
                            )
                            if (testing) {
                                DotMatrix(size = 16.dp, color = colors.control)
                            }
                        }

                        testResult?.let { res ->
                            Spacer(Modifier.height(10.dp))
                            val ok = res.outcome == ProviderTestOutcome.OK || res.outcome == ProviderTestOutcome.NO_MODELS_ENDPOINT
                            val msg = buildString {
                                append(testOutcomeLabel(res.outcome))
                                res.latencyMs?.let { append(" · $it ms") }
                                if (res.models.isNotEmpty()) append(" · ${KettuStrings.tf("%lld models", res.models.size)}")
                                if (!res.message.isNullOrBlank()) append("\n${res.message}")
                            }
                            HostBanner(text = msg, tone = if (ok) "ok" else "danger")
                        }
                    }
                }

                // API key & Auth header
                item(key = "prov_key") {
                    KettuSectionHeader(title = KettuStrings.t("Authentication"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(text = KettuStrings.t("API key"), style = KettuType.rowTitle, color = colors.ink)
                                Text(
                                    text = if (p.key.set) {
                                        "••••${p.key.last4 ?: "****"}"
                                    } else {
                                        KettuStrings.t("Not set")
                                    },
                                    style = KettuType.mono.copy(fontSize = 13.sp),
                                    color = if (p.key.set) colors.ink2 else colors.ink3,
                                )
                            }
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                KettuButton(
                                    text = if (p.key.set) KettuStrings.t("Replace") else KettuStrings.t("Set key"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = !busy,
                                    onClick = {
                                        keyDraft = ""
                                        showKeySheet = true
                                    },
                                )
                                if (p.key.set) {
                                    KettuButton(
                                        text = KettuStrings.t("Clear"),
                                        style = KettuButtonStyle.Danger,
                                        compact = true,
                                        enabled = !busy,
                                        onClick = { confirmClearKey = true },
                                    )
                                }
                            }
                        }

                        Spacer(Modifier.height(12.dp))
                        HostCardDivider(startIndent = 0.dp)
                        Spacer(Modifier.height(10.dp))
                        Text(text = KettuStrings.t("Auth header"), style = KettuType.facts, color = colors.ink3)
                        Spacer(Modifier.height(6.dp))
                        KettuSegmentedControl(
                            options = listOf(
                                ProviderAuthKind.BEARER to "Bearer",
                                ProviderAuthKind.X_API_KEY to "x-api-key",
                                ProviderAuthKind.NONE to KettuStrings.t("None (value)"),
                            ),
                            selected = p.authKind,
                            onSelect = { nextAuth ->
                                if (nextAuth != p.authKind) {
                                    save { save(p.id, providerSettingEdit(ProviderUpdatePatch(authKind = nextAuth))) }
                                }
                            },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }

                // Balance section
                if (p.balanceSpec != null || p.balance != null) {
                    item(key = "prov_balance") {
                        KettuSectionHeader(title = KettuStrings.t("Balance"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = ProviderFormat.balance(p.balance) ?: KettuStrings.t("Unavailable"),
                                        style = KettuType.navTitle.tabular,
                                        color = colors.ink,
                                    )
                                    p.balance?.error?.takeIf { it.isNotBlank() }?.let { errText ->
                                        Text(text = errText, style = KettuType.facts, color = colors.dangerStrong)
                                    }
                                }
                                if (refreshingBalance) {
                                    DotMatrix(size = 15.dp, color = colors.control)
                                } else {
                                    KettuButton(
                                        text = KettuStrings.t("Refresh"),
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        onClick = {
                                            refreshingBalance = true
                                            scope.launch {
                                                runCatching {
                                                    val updatedBal = host.client.refreshProviderBalance(p.id)
                                                    provider = provider?.copy(balance = updatedBal)
                                                }.onFailure { error = failureWords(it, host.state.value.name) }
                                                refreshingBalance = false
                                            }
                                        },
                                    )
                                }
                            }
                        }
                    }
                }

                // Endpoints section
                item(key = "prov_endpoints") {
                    KettuSectionHeader(title = KettuStrings.t("Endpoints"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text(text = "Anthropic", style = KettuType.facts, color = colors.ink3)
                            HostTextField(
                                value = anthropicDraft,
                                onValueChange = { anthropicDraft = it },
                                placeholder = "https://api.example.com/anthropic",
                                mono = true,
                            )
                            Text(text = "OpenAI Chat", style = KettuType.facts, color = colors.ink3)
                            HostTextField(
                                value = chatDraft,
                                onValueChange = { chatDraft = it },
                                placeholder = "https://api.example.com/v1",
                                mono = true,
                            )
                            Text(text = "OpenAI Responses", style = KettuType.facts, color = colors.ink3)
                            HostTextField(
                                value = responsesDraft,
                                onValueChange = { responsesDraft = it },
                                placeholder = "https://api.example.com/v1",
                                mono = true,
                            )

                            val dirty = anthropicDraft.trim() != p.endpoints.anthropic.orEmpty().trim() ||
                                chatDraft.trim() != p.endpoints.chat.orEmpty().trim() ||
                                responsesDraft.trim() != p.endpoints.responses.orEmpty().trim()

                            KettuButton(
                                text = KettuStrings.t("Save endpoints"),
                                compact = true,
                                enabled = dirty && !busy,
                                onClick = {
                                    val typed = ProviderEndpoints(
                                        anthropic = anthropicDraft,
                                        chat = chatDraft,
                                        responses = responsesDraft,
                                    )
                                    save(done = KettuStrings.t("Endpoints saved"), addresses = typed) {
                                        save(p.id, addressEdit(typed = typed, shown = p.endpoints))
                                    }
                                },
                            )

                            if (!p.presetId.isNullOrBlank()) {
                                HostCardDivider(startIndent = 0.dp)
                                HostSwitchRow(
                                    title = KettuStrings.t("Follow preset updates"),
                                    subtitle = KettuStrings.t("Keep preset model metadata and pricing updated automatically"),
                                    checked = p.followPresetUpdates,
                                    enabled = !busy,
                                    onCheckedChange = { on ->
                                        save { save(p.id, providerSettingEdit(ProviderUpdatePatch(followPresetUpdates = on))) }
                                    },
                                )
                            }
                        }
                    }
                }

                val agents = hostUi.agentsTakingProviders
                if (agents.isNotEmpty()) {
                    item(key = "prov_agents") {
                        ProviderAgentsSection(
                            host = host,
                            provider = p,
                            agents = agents,
                            configs = bindingsMap,
                            onConfigs = { bindingsMap = bindingsMap.orEmpty() + it },
                            onRead = { scope.launch { reload() } },
                        )
                    }
                }

                // Models section
                item(key = "prov_models") {
                    val filteredModels = remember(p.models, modelSearch) {
                        val q = modelSearch.trim().lowercase()
                        if (q.isEmpty()) p.models else p.models.filter {
                            it.id.lowercase().contains(q) || it.displayName.lowercase().contains(q)
                        }
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        KettuSectionHeader(
                            title = KettuStrings.t("Models"),
                            count = p.enabledModelsCount,
                            modifier = Modifier.weight(1f),
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            if (syncingModels) {
                                DotMatrix(size = 14.dp, color = colors.control)
                            } else {
                                KettuButton(
                                    text = KettuStrings.t("Sync"),
                                    icon = KettuIcon.Refresh,
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = !busy,
                                    onClick = {
                                        syncingModels = true
                                        error = null
                                        scope.launch {
                                            runCatching {
                                                syncPreview = host.client.syncProviderModels(p.id)
                                            }.onFailure { error = failureWords(it, host.state.value.name) }
                                            syncingModels = false
                                        }
                                    },
                                )
                            }
                            KettuButton(
                                text = KettuStrings.t("Add"),
                                icon = KettuIcon.Plus,
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                enabled = !busy,
                                onClick = {
                                    newModelIdDraft = ""
                                    newModelNameDraft = ""
                                    newModelCtxDraft = "128000"
                                    showAddModelDialog = true
                                },
                            )
                        }
                    }
                    Spacer(Modifier.height(6.dp))

                    if (p.models.size > 6) {
                        HostTextField(
                            value = modelSearch,
                            onValueChange = { modelSearch = it },
                            placeholder = KettuStrings.t("Filter models…"),
                        )
                        Spacer(Modifier.height(8.dp))
                    }

                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                        if (filteredModels.isEmpty()) {
                            Text(
                                text = KettuStrings.t("No models match."),
                                style = KettuType.facts,
                                color = colors.ink3,
                                modifier = Modifier.padding(14.dp),
                            )
                        } else {
                            filteredModels.forEachIndexed { idx, model ->
                                if (idx > 0) HostCardDivider()
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { editingModelContext = model }
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        Text(
                                            text = model.displayName,
                                            style = KettuType.rowTitle,
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        val meta = buildList {
                                            if (model.displayName != model.id) add(model.id)
                                            model.contextWindow?.takeIf { it > 0 }?.let { add(ProviderFormat.contextTokens(it)) }
                                            model.price?.let { pr ->
                                                add("${ProviderFormat.compactPriceAmount(pr.input, pr.currency)} / ${ProviderFormat.compactPriceAmount(pr.output, pr.currency)}")
                                            }
                                            if (model.source == ProviderModelSource.CUSTOM) add(KettuStrings.t("Custom"))
                                        }.joinToString(" · ")
                                        if (meta.isNotBlank()) {
                                            Text(
                                                text = meta,
                                                style = KettuType.facts,
                                                color = colors.ink3,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    }
                                    KettuSwitch(
                                        checked = switched[model.id] ?: model.enabled,
                                        onCheckedChange = { on ->
                                            switched = switched + (model.id to on)
                                            save(
                                                model = model.displayName,
                                                after = { if (switched[model.id] == on) switched = switched - model.id },
                                            ) { save(p.id, modelEnabledEdit(model.id, on)) }
                                        },
                                        label = model.displayName,
                                    )
                                }
                            }
                        }
                    }
                }

                // Remove provider
                item(key = "prov_remove") {
                    KettuCard(modifier = Modifier.fillMaxWidth(), borderColor = colors.dangerBorder) {
                        KettuButton(
                            text = KettuStrings.t("Remove provider"),
                            icon = KettuIcon.Trash,
                            style = KettuButtonStyle.Danger,
                            enabled = !busy,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = { confirmRemove = true },
                        )
                    }
                }
            }
        }
    }

    // Rename dialog
    if (showRenameDialog && provider != null) {
        AlertDialog(
            onDismissRequest = { showRenameDialog = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Rename provider"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                HostTextField(
                    value = renameDraft,
                    onValueChange = { renameDraft = it.take(64) },
                    placeholder = KettuStrings.t("Provider name"),
                )
            },
            confirmButton = {
                TextButton(
                    enabled = renameDraft.trim().isNotEmpty() && !busy,
                    onClick = {
                        val next = renameDraft.trim()
                        showRenameDialog = false
                        save(done = KettuStrings.t("Renamed")) {
                            save(providerId, providerSettingEdit(ProviderUpdatePatch(name = next)))
                        }
                    },
                ) { Text(KettuStrings.t("Save"), color = colors.control) }
            },
            dismissButton = {
                TextButton(onClick = { showRenameDialog = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }

    // API key bottom sheet
    if (showKeySheet && provider != null) {
        ModalBottomSheet(
            onDismissRequest = { showKeySheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 18.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(text = KettuStrings.t("Set API key"), style = KettuType.navTitle, color = colors.ink)
                Text(
                    text = KettuStrings.tf("Sent directly to %@ over your encrypted connection. This phone stores no copy.", hostUi.name),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
                HostTextField(
                    value = keyDraft,
                    onValueChange = { keyDraft = it },
                    placeholder = "sk-...",
                    mono = true,
                    secret = true,
                )
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    KettuButton(
                        text = KettuStrings.t("Cancel"),
                        style = KettuButtonStyle.Subtle,
                        modifier = Modifier.weight(1f),
                        onClick = { showKeySheet = false },
                    )
                    KettuButton(
                        text = KettuStrings.t("Save"),
                        enabled = keyDraft.trim().isNotEmpty() && !busy,
                        modifier = Modifier.weight(1f),
                        onClick = {
                            val trimmed = keyDraft.trim()
                            showKeySheet = false
                            save(done = KettuStrings.t("API key saved")) { saveKey(providerId, trimmed) }
                        },
                    )
                }
                Spacer(Modifier.height(8.dp))
            }
        }
    }

    // Sync models diff preview dialog
    syncPreview?.let { diff ->
        AlertDialog(
            onDismissRequest = { syncPreview = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Sync models"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = KettuStrings.tf("Found %lld upstream models.", diff.upstreamCount),
                        style = KettuType.body,
                        color = colors.ink,
                    )
                    Text(
                        text = KettuStrings.tf("%lld new · %lld missing · %lld unchanged", diff.added.size, diff.missing.size, diff.unchanged.size),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            },
            confirmButton = {
                TextButton(
                    enabled = diff.added.isNotEmpty() && !busy,
                    onClick = {
                        val toAdd = diff.added.map { it.toSyncedModel(enabled = true) }
                        syncPreview = null
                        save(done = KettuStrings.t("Models updated")) {
                            applySync(ProviderSyncApplyInput(providerId = providerId, add = toAdd))
                        }
                    },
                ) { Text(KettuStrings.t("Add new"), color = colors.control) }
            },
            dismissButton = {
                TextButton(onClick = { syncPreview = null }) { Text(KettuStrings.t("Close"), color = colors.ink2) }
            },
        )
    }

    // Add custom model dialog
    if (showAddModelDialog && provider != null) {
        AlertDialog(
            onDismissRequest = { showAddModelDialog = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Add custom model"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    HostTextField(
                        value = newModelIdDraft,
                        onValueChange = { newModelIdDraft = it },
                        placeholder = KettuStrings.t("Model ID (e.g. gpt-4.1)"),
                        mono = true,
                    )
                    HostTextField(
                        value = newModelNameDraft,
                        onValueChange = { newModelNameDraft = it },
                        placeholder = KettuStrings.t("Display name (optional)"),
                    )
                    HostTextField(
                        value = newModelCtxDraft,
                        onValueChange = { newModelCtxDraft = it.filter(Char::isDigit) },
                        placeholder = KettuStrings.t("Context window tokens (optional)"),
                        mono = true,
                    )
                }
            },
            confirmButton = {
                TextButton(
                    enabled = newModelIdDraft.trim().isNotEmpty() && !busy,
                    onClick = {
                        val id = newModelIdDraft.trim()
                        val added = ProviderModel(
                            id = id,
                            name = newModelNameDraft.trim().ifEmpty { null },
                            contextWindow = newModelCtxDraft.toIntOrNull()?.takeIf { it > 0 },
                            enabled = true,
                            source = ProviderModelSource.CUSTOM,
                            userModified = true,
                        )
                        showAddModelDialog = false
                        save(done = KettuStrings.t("Model added"), model = id) { save(providerId, addModelEdit(added)) }
                    },
                ) { Text(KettuStrings.t("Add"), color = colors.control) }
            },
            dismissButton = {
                TextButton(onClick = { showAddModelDialog = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }

    // Model context window editor sheet
    editingModelContext?.let { opened ->
        val current = provider
        val targetModel = current?.models?.firstOrNull { it.id == opened.id } ?: opened
        if (current != null) {
            ModalBottomSheet(
                onDismissRequest = { editingModelContext = null },
                sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
                containerColor = colors.card,
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .navigationBarsPadding()
                        .padding(horizontal = 18.dp, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(text = targetModel.displayName, style = KettuType.navTitle, color = colors.ink)
                    Text(text = KettuStrings.t("Context window"), style = KettuType.section, color = colors.ink3)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        val options: List<Int?> = listOf(null) + ProviderFormat.contextWindowPresets
                        options.forEach { preset ->
                            val selected = targetModel.contextWindow == preset
                            val label = preset?.let { ProviderFormat.contextTokens(it) } ?: KettuStrings.t("Auto")
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(9.dp))
                                    .background(if (selected) colors.primaryBg else colors.subtle)
                                    .border(0.5.dp, if (selected) colors.control else colors.line, RoundedCornerShape(9.dp))
                                    .clickable {
                                        editingModelContext = null
                                        save(model = targetModel.displayName) {
                                            save(providerId, modelContextEdit(targetModel.id, preset))
                                        }
                                    }
                                    .padding(horizontal = 12.dp, vertical = 7.dp),
                            ) {
                                Text(
                                    text = label,
                                    style = KettuType.buttonSmall,
                                    color = if (selected) colors.primaryInk else colors.ink2,
                                )
                            }
                        }
                    }
                    if (targetModel.source == ProviderModelSource.CUSTOM) {
                        KettuButton(
                            text = KettuStrings.t("Remove custom model"),
                            style = KettuButtonStyle.Danger,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = {
                                editingModelContext = null
                                save { save(providerId, removeModelEdit(targetModel.id)) }
                            },
                        )
                    }
                    Spacer(Modifier.height(8.dp))
                }
            }
        }
    }

    if (confirmClearKey) {
        AlertDialog(
            onDismissRequest = { confirmClearKey = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Clear API key?"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(KettuStrings.t("Agents using this provider will stop working until a new key is set."), style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmClearKey = false
                        save(done = KettuStrings.t("API key cleared")) { saveKey(providerId, null) }
                    },
                ) { Text(KettuStrings.t("Clear"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmClearKey = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }

    if (confirmRemove && provider != null) {
        AlertDialog(
            onDismissRequest = { confirmRemove = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.tf("Remove %@?", provider!!.name), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(KettuStrings.t("This removes the provider and its stored key from this computer."), style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmRemove = false
                        save {
                            val outcome = remove(providerId)
                            if (outcome.problem != ProviderSaveProblem.PROVIDER_GONE) return@save outcome
                            app.showToast(KettuStrings.t("Provider removed"))
                            onBack()
                            ProviderSaveOutcome()
                        }
                    },
                ) { Text(KettuStrings.t("Remove"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemove = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }
}

/** 3-step Add Provider bottom sheet: Pick Preset/Custom -> Credentials & Endpoints + Test -> Models & Create. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AddModelProviderSheet(
    host: HostModel,
    presetsState: ProviderPresetsState?,
    initialImport: ProviderImportLink? = null,
    onRefreshPresets: () -> Unit,
    /** The new provider, and why it could not be turned on for an agent that was picked. */
    onCreated: (HostModelProvider, String?) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    val presetsList = presetsState?.presets.orEmpty()
    val resolvedImport = remember(initialImport, presetsList) {
        initialImport?.let { ProviderImportGuard.resolveImport(it, presetsList) }
    }

    var step by remember(initialImport) { mutableStateOf(if (initialImport != null) 1 else 0) }
    var selectedPreset by remember(initialImport) { mutableStateOf(resolvedImport?.verifiedPreset) }
    var name by remember(initialImport) { mutableStateOf(resolvedImport?.name.orEmpty()) }
    var apiKey by remember(initialImport) { mutableStateOf(resolvedImport?.apiKey.orEmpty()) }
    var authKind by remember(initialImport) {
        mutableStateOf(resolvedImport?.authKind ?: ProviderAuthKind.BEARER)
    }
    var anthropicUrl by remember(initialImport) {
        mutableStateOf(resolvedImport?.endpoints?.anthropic.orEmpty())
    }
    var chatUrl by remember(initialImport) {
        mutableStateOf(resolvedImport?.endpoints?.chat.orEmpty())
    }
    var responsesUrl by remember(initialImport) {
        mutableStateOf(resolvedImport?.endpoints?.responses.orEmpty())
    }
    var geminiUrl by remember(initialImport) {
        mutableStateOf(resolvedImport?.endpoints?.gemini.orEmpty())
    }
    var customModelId by remember { mutableStateOf("") }
    val draftModels = remember(initialImport) {
        mutableStateListOf<ProviderModel>().apply {
            addAll(resolvedImport?.models.orEmpty())
        }
    }

    // Backfill verified preset endpoints/defaults when presets finish loading asynchronously after an import link opened.
    // Never backfill official endpoints when the link carries non-official URLs (mismatchedPreset != null).
    LaunchedEffect(initialImport, resolvedImport) {
        val resolved = resolvedImport ?: return@LaunchedEffect
        val verified = resolved.verifiedPreset ?: return@LaunchedEffect
        if (selectedPreset == null) {
            selectedPreset = verified
            if (name.isBlank()) name = resolved.name
            if (initialImport?.authKind == null) authKind = resolved.authKind
            if (anthropicUrl.isBlank()) anthropicUrl = resolved.endpoints.anthropic.orEmpty()
            if (chatUrl.isBlank()) chatUrl = resolved.endpoints.chat.orEmpty()
            if (responsesUrl.isBlank()) responsesUrl = resolved.endpoints.responses.orEmpty()
            if (geminiUrl.isBlank()) geminiUrl = resolved.endpoints.gemini.orEmpty()
            if (draftModels.isEmpty()) {
                draftModels.addAll(resolved.models)
            }
        }
    }

    fun draftEndpoints() = ProviderEndpoints(
        anthropic = anthropicUrl.trim().ifEmpty { null },
        chat = chatUrl.trim().ifEmpty { null },
        responses = responsesUrl.trim().ifEmpty { null },
        gemini = geminiUrl.trim().ifEmpty { null },
    )

    val currentEndpoints = draftEndpoints()
    val endpointAssessment = remember(
        selectedPreset,
        name,
        initialImport,
        currentEndpoints,
        presetsList,
    ) {
        ProviderImportGuard.assessEndpoints(
            selectedPreset = selectedPreset,
            claimedName = name,
            claimedPresetId = initialImport?.presetId,
            endpoints = currentEndpoints,
            presets = presetsList,
            fromImportLink = initialImport != null,
        )
    }
    // Keep preset identity for matching endpoints, or hand-picked local presets targeting a LAN/custom host.
    val effectivePreset = if (endpointAssessment.preservesPresetIdentity) selectedPreset else null

    val mergedHeaders: Map<String, String>? = remember(effectivePreset, initialImport) {
        val combined = LinkedHashMap<String, String>()
        effectivePreset?.headers?.let(combined::putAll)
        initialImport?.headers?.let(combined::putAll)
        combined.takeIf { it.isNotEmpty() }
    }
    val effectiveCurrency: String? = initialImport?.currency ?: effectivePreset?.currency

    var testing by remember { mutableStateOf(false) }
    var testResult by remember { mutableStateOf<ProviderTestResult?>(null) }
    var creating by remember { mutableStateOf(false) }
    val hostUi by host.state.collectAsState()
    /** The agents to turn it on for; none until the user picks them. */
    var pickedAgents by remember(initialImport) { mutableStateOf(emptySet<String>()) }
    var error by remember { mutableStateOf<String?>(null) }

    fun applyPreset(preset: ProviderPreset?) {
        selectedPreset = preset
        name = preset?.name.orEmpty()
        authKind = preset?.authKind ?: ProviderAuthKind.BEARER
        anthropicUrl = preset?.endpoints?.anthropic.orEmpty()
        chatUrl = preset?.endpoints?.chat.orEmpty()
        responsesUrl = preset?.endpoints?.responses.orEmpty()
        geminiUrl = preset?.endpoints?.gemini.orEmpty()
        draftModels.clear()
        preset?.models?.forEach { pm ->
            draftModels.add(pm.toProviderModel(enabled = pm.recommended != false))
        }
        testResult = null
        error = null
        step = 1
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = when (step) {
                        0 -> KettuStrings.t("Add model provider")
                        1 -> KettuStrings.t("Configure endpoint")
                        else -> KettuStrings.t("Agents and models")
                    },
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
                TextButton(onClick = onDismiss) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            }

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                when (step) {
                    0 -> {
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            HostNavRow(
                                title = KettuStrings.t("Custom API provider"),
                                subtitle = KettuStrings.t("Any OpenAI-compatible or Anthropic-compatible endpoint"),
                                icon = KettuIcon.Sliders,
                                iconTint = colors.primaryInk,
                                onClick = { applyPreset(null) },
                            )
                        }
                        val grouped = presetsState?.presets.orEmpty().groupBy { it.category }
                        if (grouped.isEmpty()) {
                            KettuButton(
                                text = KettuStrings.t("Load provider presets"),
                                icon = KettuIcon.Refresh,
                                style = KettuButtonStyle.Subtle,
                                onClick = onRefreshPresets,
                            )
                        } else {
                            ProviderPresetCategory.entries.forEach { cat ->
                                val list = grouped[cat].orEmpty()
                                if (list.isNotEmpty()) {
                                    KettuSectionHeader(title = presetCategoryLabel(cat), count = list.size)
                                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                                        list.forEachIndexed { idx, preset ->
                                            if (idx > 0) HostCardDivider()
                                            HostNavRow(
                                                title = preset.name,
                                                subtitle = preset.endpoints.primaryHost ?: KettuStrings.tf("%lld models", preset.models.size),
                                                icon = KettuIcon.Chip,
                                                onClick = { applyPreset(preset) },
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }

                    1 -> {
                        ProviderImportVerificationBanners(
                            initialImport = initialImport,
                            resolvedImport = resolvedImport,
                            effectivePreset = effectivePreset,
                            assessment = endpointAssessment,
                        )

                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                HostTextField(
                                    value = name,
                                    onValueChange = { name = it },
                                    placeholder = KettuStrings.t("Provider name"),
                                )
                                HostTextField(
                                    value = apiKey,
                                    onValueChange = { apiKey = it },
                                    placeholder = KettuStrings.t("API key (optional for local)"),
                                    mono = true,
                                    secret = true,
                                )
                                KettuSegmentedControl(
                                    options = listOf(
                                        ProviderAuthKind.BEARER to "Bearer",
                                        ProviderAuthKind.X_API_KEY to "x-api-key",
                                        ProviderAuthKind.NONE to KettuStrings.t("None (value)"),
                                    ),
                                    selected = authKind,
                                    onSelect = { authKind = it },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                Text(text = "OpenAI Chat URL", style = KettuType.facts, color = colors.ink3)
                                HostTextField(
                                    value = chatUrl,
                                    onValueChange = { chatUrl = it },
                                    placeholder = "https://api.example.com/v1",
                                    mono = true,
                                )
                                Text(text = "Anthropic URL", style = KettuType.facts, color = colors.ink3)
                                HostTextField(
                                    value = anthropicUrl,
                                    onValueChange = { anthropicUrl = it },
                                    placeholder = "https://api.example.com/anthropic",
                                    mono = true,
                                )
                                Text(text = "OpenAI Responses URL", style = KettuType.facts, color = colors.ink3)
                                HostTextField(
                                    value = responsesUrl,
                                    onValueChange = { responsesUrl = it },
                                    placeholder = "https://api.example.com/v1",
                                    mono = true,
                                )

                                val builtEndpoints = draftEndpoints()
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    KettuButton(
                                        text = if (testing) KettuStrings.t("Testing…") else KettuStrings.t("Test connection"),
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        enabled = !testing && builtEndpoints.availableProtocols.isNotEmpty(),
                                        onClick = {
                                            testing = true
                                            error = null
                                            scope.launch {
                                                runCatching {
                                                    host.client.testProvider(
                                                        ProviderTestInput(
                                                            endpoints = builtEndpoints,
                                                            authKind = authKind,
                                                            headers = mergedHeaders,
                                                            apiKey = apiKey.trim().ifEmpty { null },
                                                        ),
                                                    )
                                                }.onSuccess { res ->
                                                    testResult = res
                                                    res.models.forEach { disc ->
                                                        if (draftModels.none { it.id == disc.id }) {
                                                            draftModels.add(disc.toSyncedModel(enabled = draftModels.size < 8))
                                                        }
                                                    }
                                                }.onFailure { error = failureWords(it, host.state.value.name) }
                                                testing = false
                                            }
                                        },
                                    )
                                    if (testing) DotMatrix(size = 14.dp, color = colors.control)
                                }

                                testResult?.let { res ->
                                    val ok = res.outcome == ProviderTestOutcome.OK || res.outcome == ProviderTestOutcome.NO_MODELS_ENDPOINT
                                    HostBanner(
                                        text = buildString {
                                            append(testOutcomeLabel(res.outcome))
                                            res.latencyMs?.let { append(" · $it ms") }
                                            if (res.models.isNotEmpty()) append(" · ${KettuStrings.tf("%lld models", res.models.size)}")
                                        },
                                        tone = if (ok) "ok" else "danger",
                                    )
                                }
                            }
                        }

                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            KettuButton(
                                text = KettuStrings.t("Back"),
                                style = KettuButtonStyle.Subtle,
                                modifier = Modifier.weight(1f),
                                onClick = { step = 0 },
                            )
                            val hasUrl = anthropicUrl.isNotBlank() ||
                                chatUrl.isNotBlank() ||
                                responsesUrl.isNotBlank() ||
                                geminiUrl.isNotBlank()
                            KettuButton(
                                text = KettuStrings.t("Next"),
                                enabled = name.trim().isNotEmpty() && hasUrl,
                                modifier = Modifier.weight(1f),
                                onClick = { step = 2 },
                            )
                        }
                    }

                    else -> {
                        ProviderImportVerificationBanners(
                            initialImport = initialImport,
                            resolvedImport = resolvedImport,
                            effectivePreset = effectivePreset,
                            assessment = endpointAssessment,
                        )
                        val draft = HostModelProvider(id = "", name = name, endpoints = draftEndpoints())
                        val able = hostUi.agentsTakingProviders.filter { draft.reaches(it) }
                        if (able.isNotEmpty()) {
                            ProviderAgentPicks(agents = able, picked = pickedAgents, onPicked = { pickedAgents = it })
                        }
                        KettuSectionHeader(title = KettuStrings.t("Models"), count = draftModels.count { it.enabled })
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                HostTextField(
                                    value = customModelId,
                                    onValueChange = { customModelId = it },
                                    placeholder = KettuStrings.t("Add model ID…"),
                                    mono = true,
                                    modifier = Modifier.weight(1f),
                                )
                                KettuButton(
                                    text = KettuStrings.t("Add"),
                                    compact = true,
                                    enabled = customModelId.trim().isNotEmpty(),
                                    onClick = {
                                        val id = customModelId.trim()
                                        if (draftModels.none { it.id == id }) {
                                            draftModels.add(0, ProviderModel(id = id, enabled = true, source = ProviderModelSource.CUSTOM))
                                        }
                                        customModelId = ""
                                    },
                                )
                            }
                        }

                        if (draftModels.isNotEmpty()) {
                            KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                                draftModels.forEachIndexed { idx, model ->
                                    if (idx > 0) HostCardDivider()
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .kettuSwitchRow(
                                                checked = model.enabled,
                                                onCheckedChange = { on ->
                                                    draftModels[idx] = model.copy(enabled = on)
                                                },
                                            )
                                            .padding(horizontal = 14.dp, vertical = 10.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Text(
                                            text = model.displayName,
                                            style = KettuType.rowTitle,
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f),
                                        )
                                        KettuSwitch(
                                            checked = model.enabled,
                                            onCheckedChange = { on ->
                                                draftModels[idx] = model.copy(enabled = on)
                                            },
                                            decorative = true,
                                        )
                                    }
                                }
                            }
                        }

                        if (!error.isNullOrBlank()) {
                            HostBanner(text = error!!, tone = "danger")
                        }

                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            KettuButton(
                                text = KettuStrings.t("Back"),
                                style = KettuButtonStyle.Subtle,
                                modifier = Modifier.weight(1f),
                                onClick = { step = 1 },
                            )
                            KettuButton(
                                text = if (creating) KettuStrings.t("Creating…") else KettuStrings.t("Create"),
                                enabled = !creating && name.trim().isNotEmpty(),
                                modifier = Modifier.weight(1f),
                                onClick = {
                                    creating = true
                                    error = null
                                    scope.launch {
                                        runCatching {
                                            host.client.createProvider(
                                                ProviderCreateInput(
                                                    name = name.trim(),
                                                    icon = effectivePreset?.icon,
                                                    presetId = effectivePreset?.id,
                                                    followPresetUpdates = effectivePreset != null,
                                                    endpoints = draftEndpoints(),
                                                    authKind = authKind,
                                                    headers = mergedHeaders,
                                                    apiKey = apiKey.trim().ifEmpty { null },
                                                    currency = effectiveCurrency,
                                                    balanceSpec = effectivePreset?.balance,
                                                    models = draftModels.toList(),
                                                ),
                                            )
                                        }.onSuccess { created ->
                                            val ids = able.map { it.id }.filter { it in pickedAgents }
                                            val failure = if (ids.isEmpty()) null else try {
                                                host.switchProvider(created, on = true, agentIds = ids).failure
                                            } catch (e: CancellationException) {
                                                throw e
                                            } catch (e: Exception) {
                                                failureWords(e, host.state.value.name)
                                            }
                                            creating = false
                                            onCreated(created, failure)
                                        }.onFailure { err ->
                                            creating = false
                                            error = failureWords(err, host.state.value.name)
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

/**
 * Verification and warning banners shown when importing a provider from a link or configuring
 * endpoints that diverge from an official preset or use unencrypted `http://`.
 */
@Composable
private fun ProviderImportVerificationBanners(
    initialImport: ProviderImportLink?,
    resolvedImport: ResolvedProviderImport?,
    effectivePreset: ProviderPreset?,
    assessment: ProviderEndpointAssessment,
) {
    val colors = Palette.colors
    val mismatched = assessment.mismatchedPreset
    val hasKey = !initialImport?.apiKey.isNullOrEmpty()

    if (mismatched != null) {
        val officialHosts = assessment.expectedOfficialHosts.joinToString(", ")
        val actualAddresses = assessment.endpointUrls.joinToString("\n")
        ProviderImportNoticeCard(
            tone = "warn",
            icon = KettuIcon.Alert,
            title = KettuStrings.tf("Address does not match %@", mismatched.name),
            body = buildString {
                if (officialHosts.isNotEmpty()) {
                    append(KettuStrings.tf("Official %@ host: %@", mismatched.name, officialHosts))
                    append('\n')
                }
                append(
                    KettuStrings.t(
                        "This provider will be added as a custom endpoint, not the official preset. Only continue if you trust this address.",
                    ),
                )
            },
            actualAddress = actualAddresses.takeIf { it.isNotEmpty() },
            tag = if (hasKey) KettuStrings.t("API key prefilled (masked)") else null,
        )
    } else if (initialImport != null && effectivePreset != null) {
        ProviderImportNoticeCard(
            tone = "ok",
            icon = KettuIcon.ShieldCheck,
            title = KettuStrings.t("Prefilled from built-in preset"),
            body = KettuStrings.t("Matched a catalog preset. Endpoints are verified; review before creating."),
            actualAddress = assessment.endpointUrls.joinToString("\n").takeIf { it.isNotEmpty() },
            tag = if (hasKey) KettuStrings.t("API key prefilled (masked)") else null,
        )
    } else if (initialImport != null) {
        val unknownPresetId = resolvedImport?.unknownPresetId
        ProviderImportNoticeCard(
            tone = "warn",
            icon = KettuIcon.Shield,
            title = KettuStrings.t("Prefilled from an external link"),
            body = buildString {
                append(KettuStrings.t("Verify the actual address below before testing or creating."))
                if (!unknownPresetId.isNullOrBlank()) {
                    append('\n')
                    append(
                        KettuStrings.tf(
                            "Preset “%@” is not in this catalog; using the custom address from the link instead.",
                            unknownPresetId,
                        ),
                    )
                }
            },
            actualAddress = assessment.endpointUrls.joinToString("\n").takeIf { it.isNotEmpty() },
            tag = if (hasKey) KettuStrings.t("API key prefilled (masked)") else null,
        )
    }

    if (assessment.hasUnencryptedHttp) {
        HostBanner(
            title = KettuStrings.t("Unencrypted HTTP endpoint"),
            text = KettuStrings.tf(
                "Requests and API keys sent to %@ are not encrypted in transit. Use https:// unless this is a trusted local network.",
                assessment.unencryptedHttpUrls.joinToString(", "),
            ),
            icon = KettuIcon.Alert,
            tone = "danger",
        )
    }
}

@Composable
private fun ProviderImportNoticeCard(
    tone: String,
    icon: KettuIcon,
    title: String,
    body: String,
    actualAddress: String?,
    tag: String?,
) {
    val colors = Palette.colors
    val (bg, border, fg) = when (tone) {
        "ok" -> Triple(colors.successTint, colors.successEdge, colors.success)
        "danger" -> Triple(colors.dangerTint, colors.dangerBorder, colors.dangerStrong)
        else -> Triple(colors.warningTint, colors.warning.copy(alpha = 0.25f), colors.warning)
    }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(bg)
            .border(0.5.dp, border, RoundedCornerShape(12.dp))
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = icon, size = 18.dp, tint = fg, modifier = Modifier.padding(top = 1.dp))
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = title,
                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                    color = fg,
                )
                Text(
                    text = body,
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            }
        }
        if (!actualAddress.isNullOrBlank()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(8.dp))
                    .background(colors.card.copy(alpha = 0.72f))
                    .border(0.5.dp, colors.line, RoundedCornerShape(8.dp))
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = KettuStrings.t("Actual address"),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
                SelectionContainer {
                    Text(
                        text = actualAddress,
                        style = KettuType.mono,
                        color = colors.ink,
                    )
                }
            }
        }
        if (!tag.isNullOrBlank()) {
            KettuTag(text = tag)
        }
    }
}

private fun protocolLabel(proto: ProviderProtocol): String = when (proto) {
    ProviderProtocol.ANTHROPIC -> "Anthropic"
    ProviderProtocol.CHAT -> "OpenAI Chat"
    ProviderProtocol.RESPONSES -> "Responses"
    ProviderProtocol.GEMINI -> "Gemini"
}

private fun presetCategoryLabel(cat: ProviderPresetCategory): String = when (cat) {
    ProviderPresetCategory.OFFICIAL -> KettuStrings.t("Official")
    ProviderPresetCategory.CODING_PLAN -> KettuStrings.t("Coding plans")
    ProviderPresetCategory.AGGREGATOR -> KettuStrings.t("Aggregators")
    ProviderPresetCategory.LOCAL -> KettuStrings.t("Local")
}

private fun connectionStateLabel(state: ProviderConnectionState): String = when (state) {
    ProviderConnectionState.CONNECTED -> KettuStrings.t("Connected")
    ProviderConnectionState.AUTH_ERROR -> KettuStrings.t("Auth error")
    ProviderConnectionState.UNREACHABLE -> KettuStrings.t("Unreachable")
    ProviderConnectionState.ERROR -> KettuStrings.t("Error")
    ProviderConnectionState.UNKNOWN -> KettuStrings.t("Not tested")
}

private fun testOutcomeLabel(outcome: ProviderTestOutcome): String = when (outcome) {
    ProviderTestOutcome.OK -> KettuStrings.t("Connection verified")
    ProviderTestOutcome.NO_MODELS_ENDPOINT -> KettuStrings.t("Reachable (no /models list)")
    ProviderTestOutcome.AUTH_ERROR -> KettuStrings.t("Authentication failed")
    ProviderTestOutcome.UNREACHABLE -> KettuStrings.t("Endpoint unreachable")
    ProviderTestOutcome.ERROR -> KettuStrings.t("Connection test failed")
}
