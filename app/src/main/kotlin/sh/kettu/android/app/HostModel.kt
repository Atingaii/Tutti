package cn.sparkon.tutti.app

import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import java.util.EnumMap
import java.util.EnumSet
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.files.FileEditorDraftStore
import cn.sparkon.tutti.ui.marketplace.MarketplaceStateHolder
import sh.kettu.kit.account.DaemonDelegationMode
import sh.kettu.kit.client.BotScreens
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.ProviderSaves
import sh.kettu.kit.client.MobileDeviceClient
import sh.kettu.kit.client.MobileDeviceListWatcher
import sh.kettu.kit.client.RemoteDesktopClient
import sh.kettu.kit.client.SessionListDelta
import sh.kettu.kit.client.SessionWatchCoordinator
import sh.kettu.kit.client.TerminalClient
import sh.kettu.kit.client.answerBotChannelGroup
import sh.kettu.kit.client.answerBotChannelReply
import sh.kettu.kit.client.answerBotMemoryProposal
import sh.kettu.kit.client.answerBotTargetAccess
import sh.kettu.kit.client.archiveBotChat
import sh.kettu.kit.client.archiveBotRequests
import sh.kettu.kit.client.archiveDoneBotRequests
import sh.kettu.kit.client.bindBotChannel
import sh.kettu.kit.client.bot
import sh.kettu.kit.client.botChannelsList
import sh.kettu.kit.client.botDeliveryAction
import sh.kettu.kit.client.botMemoryProposals
import sh.kettu.kit.client.botSpaceAdd
import sh.kettu.kit.client.botSpaceList
import sh.kettu.kit.client.botTargets
import sh.kettu.kit.client.botWorkspaceClean
import sh.kettu.kit.client.botWorkspaceList
import sh.kettu.kit.client.botWorkspaceRead
import sh.kettu.kit.client.botWorkspaceReveal
import sh.kettu.kit.client.bots
import sh.kettu.kit.client.cancelBotRequest
import sh.kettu.kit.client.cancelConnect
import sh.kettu.kit.client.cancelUpdate
import sh.kettu.kit.client.checkBotFolder
import sh.kettu.kit.client.checkForUpdate
import sh.kettu.kit.client.configureBotChannel
import sh.kettu.kit.client.confirmUpdate
import sh.kettu.kit.client.connectBotChannel
import sh.kettu.kit.client.copyBotWorkAsMySession
import sh.kettu.kit.client.createBot
import sh.kettu.kit.client.createBotWebhook
import sh.kettu.kit.client.deleteBot
import sh.kettu.kit.client.deleteBotChat
import sh.kettu.kit.client.detachBotSession
import sh.kettu.kit.client.botGroups as rpcBotGroups
import sh.kettu.kit.client.disconnectBotChannel
import sh.kettu.kit.client.dismissIdleBots
import sh.kettu.kit.client.dismissUpdate
import sh.kettu.kit.client.dispatchBot
import sh.kettu.kit.client.downloadUpdate
import sh.kettu.kit.client.exportBot
import sh.kettu.kit.client.gitStatus as rpcGitStatus
import sh.kettu.kit.client.gitUnwatch as rpcGitUnwatch
import sh.kettu.kit.client.PendingSend
import sh.kettu.kit.client.SendOnce
import sh.kettu.kit.client.handoffToBot
import sh.kettu.kit.client.moveBotHome
import sh.kettu.kit.client.moveBotRequest
import sh.kettu.kit.client.moveBotRequestToFront
import sh.kettu.kit.client.newBotChat
import sh.kettu.kit.client.prepareProtocolConverter
import sh.kettu.kit.client.removeBotChannelGroup
import sh.kettu.kit.client.removeBotWebhook
import sh.kettu.kit.client.renameBotChat
import sh.kettu.kit.client.resetBotMain
import sh.kettu.kit.client.restoreBotChat
import sh.kettu.kit.client.rotateBotWebhook
import sh.kettu.kit.client.sendBotChat
import sh.kettu.kit.client.setBotChatLevel
import sh.kettu.kit.client.setBotDefaultChat
import sh.kettu.kit.client.listAllAgentProviders
import sh.kettu.kit.client.listProviders
import sh.kettu.kit.client.listSshLeases
import sh.kettu.kit.client.setAgentDefaultProvider
import sh.kettu.kit.client.revokeSshLease
import sh.kettu.kit.client.sshVault
import sh.kettu.kit.client.unarchiveBotRequests
import sh.kettu.kit.client.unbindBotChannelOwner
import sh.kettu.kit.client.updateBotWebhook
import sh.kettu.kit.client.uploadBotAvatar
import sh.kettu.kit.client.deleteTask as rpcDeleteTask
import sh.kettu.kit.client.hostDetails
import sh.kettu.kit.client.hostSettings
import sh.kettu.kit.client.issue
import sh.kettu.kit.client.kettuCommands
import sh.kettu.kit.client.moveProject as rpcMoveProject
import sh.kettu.kit.client.noProject as rpcNoProject
import sh.kettu.kit.client.pinBot as rpcPinBot
import sh.kettu.kit.client.pinProject as rpcPinProject
import sh.kettu.kit.client.pluginRefs
import sh.kettu.kit.client.removeProject as rpcRemoveProject
import sh.kettu.kit.client.updateRoutine as rpcUpdateRoutine
import sh.kettu.kit.client.updateTask as rpcUpdateTask
import sh.kettu.kit.model.IssueLookup
import sh.kettu.kit.model.SessionBrowserTab
import sh.kettu.kit.model.SessionBrowserTabsTracker
import sh.kettu.kit.model.SessionSnapshot
import sh.kettu.kit.model.SessionViewer
import sh.kettu.kit.model.browserTabs
import sh.kettu.kit.client.readBotAvatar
import sh.kettu.kit.client.restartToUpdate
import sh.kettu.kit.client.retryPendingBotRequest
import sh.kettu.kit.client.sendBotMain
import sh.kettu.kit.client.sessionOutputs
import sh.kettu.kit.client.setBotPaused
import sh.kettu.kit.client.startBotChannelPairing
import sh.kettu.kit.client.taskSessions
import sh.kettu.kit.client.tasks
import sh.kettu.kit.client.testBotChannel
import sh.kettu.kit.client.unwatchLoad
import sh.kettu.kit.client.updateBot
import sh.kettu.kit.client.updateProject
import sh.kettu.kit.client.updateProjectIcon
import sh.kettu.kit.client.updateStatus
import sh.kettu.kit.client.watchLoad
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.AgentDefaultProviderChoice
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentProviderRouting
import sh.kettu.kit.model.AgentProvidersConfig
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.BotGroupsState
import sh.kettu.kit.model.BotPin
import sh.kettu.kit.model.CachedLists
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.PinScope
import sh.kettu.kit.model.PinSnapshot
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.BotAvatar
import sh.kettu.kit.model.BotChanges
import sh.kettu.kit.model.BotChannelBinding
import sh.kettu.kit.model.BotChannelBindingPatch
import sh.kettu.kit.model.BotChannelConfigPatch
import sh.kettu.kit.model.BotChannelTestResult
import sh.kettu.kit.model.BotChannelView
import sh.kettu.kit.model.BotChatStart
import sh.kettu.kit.model.BotCheckFolderResult
import sh.kettu.kit.model.BotCopiedSessionResult
import sh.kettu.kit.model.BotDeliveryAction
import sh.kettu.kit.model.BotDispatchParams
import sh.kettu.kit.model.BotDraft
import sh.kettu.kit.model.BotExportResult
import sh.kettu.kit.model.BotGrantLevel
import sh.kettu.kit.model.BotHandoffResult
import sh.kettu.kit.model.BotHostProjectMode
import sh.kettu.kit.model.BotHostTarget
import sh.kettu.kit.model.BotList
import sh.kettu.kit.model.BotMemoryProposal
import sh.kettu.kit.model.BotNewChatResult
import sh.kettu.kit.model.BotPairingCode
import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.BotSendMainResult
import sh.kettu.kit.model.BotSpaceList
import sh.kettu.kit.model.BotTargetAccessDecision
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.BotWebhookInput
import sh.kettu.kit.model.BotWebhookSecretResult
import sh.kettu.kit.model.BotWorkspaceEntry
import sh.kettu.kit.model.BotWorkspaceFileContent
import sh.kettu.kit.model.BotWorkspaceList
import sh.kettu.kit.model.ManagedSshServer
import sh.kettu.kit.model.SshAccessLease
import sh.kettu.kit.model.SubagentIndex
import sh.kettu.kit.model.CachedThread
import sh.kettu.kit.model.DeviceCache
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.FieldPatch
import sh.kettu.kit.model.GitStatus
import sh.kettu.kit.model.HostAdminEvent
import sh.kettu.kit.model.HostCache
import sh.kettu.kit.model.HostDetails
import sh.kettu.kit.model.HostDiagnosticsStatus
import sh.kettu.kit.model.HostEventMessage
import sh.kettu.kit.model.HostLoad
import sh.kettu.kit.model.HostLoadProtocol
import sh.kettu.kit.model.HostSettings
import sh.kettu.kit.model.HostUpdateStatus
import sh.kettu.kit.model.HostUpdateTracker
import sh.kettu.kit.model.KettuCommand
import sh.kettu.kit.model.LiveLoad
import sh.kettu.kit.model.NoProject
import sh.kettu.kit.model.OpenRequests
import sh.kettu.kit.model.PlanLimit
import sh.kettu.kit.model.PluginMentionDecl
import sh.kettu.kit.model.PluginRefSource
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectIcon
import sh.kettu.kit.model.QuestionAnswer
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.RoutineChange
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionDraft
import sh.kettu.kit.model.SessionOutputs
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.SessionWork
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ThreadState
import sh.kettu.kit.model.UpdateConfirmationAction
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.WorktreeInspection
import sh.kettu.kit.model.clockOffsetAfter
import sh.kettu.kit.model.filterActiveUserSessions
import sh.kettu.kit.model.filterArchivedSessions
import sh.kettu.kit.model.filterVisibleSessions
import sh.kettu.kit.model.isSessionArchived
import sh.kettu.kit.model.served
import sh.kettu.kit.model.work
import sh.kettu.kit.push.HostAttention
import sh.kettu.kit.push.NotificationChoices
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.ClosingReason
import sh.kettu.kit.remote.ConnectionFailure
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.DirectAddress
import sh.kettu.kit.remote.HostReach
import sh.kettu.kit.remote.HostRelay
import sh.kettu.kit.remote.HostRelayPreference
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.OwnRelay
import sh.kettu.kit.remote.OwnRelayEndpoint
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayGroup
import sh.kettu.kit.remote.RelayPolicy
import sh.kettu.kit.remote.RelayProblem
import sh.kettu.kit.remote.RelayRegionService
import sh.kettu.kit.remote.RemoteChannel
import sh.kettu.kit.remote.SESSION_LIST_DELTA_FEATURE

/** Persisted reading scroll position for a session across navigation and reconnects. */
data class SessionReadAnchor(
    val rowKey: String,
    val offsetPx: Int,
    val followBottom: Boolean,
)

/** 电脑列表与管理入口展示的更新实时徽标。 */
data class HostUpdateBadge(
    val label: String,
    val tone: Tone,
) {
    enum class Tone { Blue, Fox }
}

/** 单台已配对电脑的响应式 UI 状态快照。 */
@Immutable
data class HostUiState(
    val id: String,
    val name: String,
    val platform: String? = null,
    val version: String? = null,
    val deviceName: String? = null,
    val accountId: String? = null,
    val linkVisual: HostLinkVisual = HostLinkVisual.Offline,
    val reach: HostReach? = null,
    val reachLabel: String = "",
    /** Own relay origin when the computer configures a host-run relay; null when none. */
    val ownRelay: String? = null,
    /** Short display name (host or host:port) for the own relay; null when none. */
    val ownRelayName: String? = null,
    /** Whether the configured owner-hosted relay endpoint carries a TLS SPKI certificate pin. */
    val ownRelayPinned: Boolean = false,
    /** All configured self-hosted relays advertised by this host (0..5). */
    val ownRelays: List<OwnRelayEndpoint> = emptyList(),
    /** Cloud relay groups advertised by this host (`official` and/or `community`), or null for legacy hosts. */
    val relayGroups: List<RelayGroup>? = null,
    /** Host-advertised relay routing policy (`priority` / `auto` + ordered slots), or null for legacy hosts. */
    val relayPolicy: RelayPolicy? = null,
    /** Whether this host can also be reached through Kettu cloud relays. */
    val usesKettuRelay: Boolean = true,
    /** Whether the official relay can currently be used for this host (host supports + account signed in + toggle on). */
    val officialRelayActive: Boolean = usesKettuRelay,
    /** Per-host relay route override (`follow`, `auto`, `prefer:*`, or legacy `own`/`official`). */
    val relayRoutePreference: HostRelayPreference = HostRelayPreference.FOLLOW,
    /** Direct LAN/VPN addresses last reported by this host. */
    val directAddresses: List<DirectAddress> = emptyList(),
    /** 最近一次连接失败或离线时的中继归因。 */
    val missedProblem: RelayProblem? = null,
    /** Structured failure reason for the latest failed connection/reconnection attempt. */
    val failureReason: ConnectionFailure? = null,
    /** 主机主动关闭连接时的终止原因（如已移除、需升级版本等）。 */
    val closingReason: ClosingReason? = null,
    val lastOnlineMs: Long? = null,
    /** Timestamp (epoch ms) when this host last lost its connection, used for live reconnect elapsed minutes. */
    val disconnectedAtMs: Long? = null,
    /** How far this phone's clock is ahead of this computer's, or 0 when not known. */
    val clockOffsetMs: Long = 0L,
    val retryAttempt: Int = 0,
    val retryUntilMs: Long = 0L,
    val terminalAllowed: Boolean = false,
    val updateReadyVersion: String? = null,
    /** 主机 `host.info` 详情与能力标记（含 `updates`、`remoteUpdateFlow` 等）。 */
    val hostDetails: HostDetails? = null,
    /** Whether Kettu Cloud features are enabled on this host (defaults to true until read). */
    val cloudEnabled: Boolean = true,
    /** Host `general.defaultAgent` setting (trimmed, null when unset or before settings load). */
    val defaultAgentId: String? = null,
    /** Host `disabledAgents` IDs from `settings.get` / `settings.changed`. */
    val disabledAgentIds: Set<String> = emptySet(),
    /** Whether host settings have been loaded via `settings.get`, `settings.update`, or `settings.changed`. */
    val hostSettingsLoaded: Boolean = false,
    /** Latest host diagnostics & debug status from `diagnostics.status` / `diagnostics.changed`. */
    val diagnosticsStatus: HostDiagnosticsStatus? = null,
    /** 远程更新全生命周期客户端状态机（含瞬时操作态、跨断连重启会话与升级完成提示）。 */
    val updateTracker: HostUpdateTracker = HostUpdateTracker(),
    val load: HostLoad? = null,
    val liveLoad: LiveLoad? = null,
    val sessions: List<SessionSummary> = emptyList(),
    val tasks: List<TaskSummary> = emptyList(),
    /** Loaded workflow step session summaries (`tasks.sessions`), kept out of `sessions.list` by the host. */
    val taskSessionsById: Map<String, SessionSummary> = emptyMap(),
    /** Host RPC methods known to return `unknown_method` on this computer during the session. */
    val unsupportedTaskMethods: Set<String> = emptySet(),
    val bots: List<BotView> = emptyList(),
    val botRequests: List<BotRequest> = emptyList(),
    val botChannels: List<BotChannelView> = emptyList(),
    /** Host-persisted Bot pins from `bots.groups` and `bot.groupsChanged`. */
    val botPins: Map<String, BotPin> = emptyMap(),
    val botTargets: List<BotHostTarget> = emptyList(),
    val sshServers: List<ManagedSshServer> = emptyList(),
    /** 主机当前活跃的托管 SSH 会话访问租约列表（来自 `ssh.listLeases` / `ssh.leases` 事件）。 */
    val sshLeases: List<SshAccessLease> = emptyList(),
    val botMemoryProposals: Map<String, List<BotMemoryProposal>> = emptyMap(),
    val projects: List<Project> = emptyList(),
    /** Desktop sort orders for the No project and Pinned sidebar groups. */
    val noProject: NoProject? = null,
    val agents: List<AgentStatus> = emptyList(),
    val agentOptions: List<AgentOptions> = emptyList(),
    /** Host model providers (`providers.list`), refreshed on connect and `providers.changed`. */
    val providers: List<HostModelProvider> = emptyList(),
    /** Per-agent model provider bindings and defaults (`agentProviders.listAll`). */
    val agentProviders: Map<String, AgentProvidersConfig> = emptyMap(),
    /** Connection-scoped prepared session used by New Session to discover live model options. */
    val prepared: SessionSummary? = null,
    /** Increments on each fresh online connection so screens can re-open prepared sessions. */
    val connectionEpoch: Long = 0L,
    /** Increments whenever the host requests a full session resync after dropping queued patches. */
    val resyncEpoch: Long = 0L,
    val openRequests: List<OpenRequests> = emptyList(),
    val planLimits: List<PlanLimit> = emptyList(),
    /** Installed plugin `@` mention & link-card sources returned by `plugins.refs`. */
    val pluginRefSources: List<PluginRefSource> = emptyList(),
    /** 主机插件与用户目录提供的 Kettu 斜杠命令（来自 `commands.list`）。 */
    val kettuCommands: List<KettuCommand> = emptyList(),
    /** Open desktop browser tabs attached to each session (from `browser.tabs` RPC and events). */
    val browserTabsBySession: Map<String, List<SessionBrowserTab>> = emptyMap(),
    /** Other connected windows/devices currently viewing each session (from `session.viewers` events). */
    val sessionViewers: Map<String, List<SessionViewer>> = emptyMap(),
    val loaded: Boolean = false,
    val actionError: String? = null,
) {
    /** One of this computer's times by this phone's clock, for counting how long ago it was or to it. */
    fun phoneTime(hostTimeMs: Double): Double =
        if (hostTimeMs > 0.0) hostTimeMs + clockOffsetMs else hostTimeMs

    /** Now by this computer's clock, to compare with a time it sent. */
    fun hostNow(phoneNowMs: Long = System.currentTimeMillis()): Double =
        (phoneNowMs - clockOffsetMs).toDouble()

    /** True when this computer advertises `NoProject.sidebarPins` (supports global pins and `bots.pin`). */
    val supportsSidebarPins: Boolean
        get() = noProject?.sidebarPins == true

    /** 当前活跃的托管 SSH 租约 ID 集合，供时间轴已授权条目的「撤销」按钮状态判断。 */
    val activeSshLeaseIds: Set<String>
        get() = sshLeases.mapTo(HashSet()) { it.id }

    /** Flattened list of `(plugin, mentionSource)` pairs available for composer `@` search. */
    val pluginMentionSources: List<Pair<PluginRefSource, PluginMentionDecl>>
        get() = pluginRefSources.flatMap { plugin -> plugin.mentions.map { plugin to it } }
    /** True when both a cloud relay and at least one owner-hosted relay are available for this host. */
    val hasDualRelay: Boolean
        get() = (ownRelay != null || ownRelays.isNotEmpty()) && usesKettuRelay

    /** True when this host advertises multi-relay combinations, groups, or routing policy. */
    val hasMultiRelay: Boolean
        get() = ownRelays.size >= 2 || relayPolicy != null || relayGroups != null || hostDetails?.multiRelay == true

    /** True when this host offers more than one selectable relay route (multi-relay, dual-relay, or multi-group). */
    val hasConfigurableRoutes: Boolean
        get() = hasMultiRelay || hasDualRelay || (relayGroups?.size ?: 0) >= 2

    /** Current direct LAN/VPN address if connected directly, or the first saved direct address. */
    val primaryDirectAddress: DirectAddress?
        get() = (reach as? HostReach.Direct)?.address ?: directAddresses.firstOrNull()

    /** Looks up a project's custom icon by its primary folder path, or null for the default folder. */
    fun projectIcon(path: String?): ProjectIcon? {
        if (path.isNullOrBlank()) return null
        return projects.firstOrNull { it.path == path }?.icon
    }

    /** Looks up a project by path. */
    fun project(path: String): Project? = projects.firstOrNull { it.path == path }

    /** Display name for a project path, falling back to basename or "No project". */
    fun projectName(path: String?): String {
        if (path.isNullOrBlank()) return KettuStrings.t("No project")
        return projects.firstOrNull { it.path == path }?.name
            ?: path.trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\').ifBlank { path }
    }

    /** Looks up an agent's display name, falling back to "the agent". */
    fun agentName(agentId: String?): String =
        agents.firstOrNull { it.id == agentId }?.name ?: KettuStrings.t("the agent")

    /** Agents eligible to power a Bot (requires MCP-over-HTTP support when declared). */
    val botAgentChoices: List<AgentStatus>
        get() = agents.filter { it.capabilities?.mcpHttp != false }

    /** Looks up a Bot by id. */
    fun bot(botId: String): BotView? = bots.firstOrNull { it.id == botId }

    fun agentProviderConfig(agentId: String): AgentProvidersConfig =
        agentProviders[agentId] ?: AgentProvidersConfig()

    fun isOfficialDisabled(agentId: String): Boolean =
        AgentProviderRouting.supportsModelProviders(agentId) &&
            agentProviderConfig(agentId).isOfficialDisabled

    fun boundProviders(agentId: String): List<HostModel.BoundProvider> {
        if (!AgentProviderRouting.supportsModelProviders(agentId)) return emptyList()
        val byId = providers.associateBy { it.id }
        val config = agentProviderConfig(agentId)
        val out = mutableListOf<HostModel.BoundProvider>()
        for (binding in config.bindings) {
            val provider = byId[binding.providerId] ?: continue
            val proto = AgentProviderRouting.resolveRoute(agentId, provider, binding).upstreamProtocolOrNull ?: continue
            val models = provider.models.filter { AgentProviderRouting.takesModel(it.id, agentId) }
            out.add(
                HostModel.BoundProvider(
                    provider = provider.copy(models = models), protocol = proto, mainModel = binding.mainModel,
                ),
            )
        }
        return out
    }

    fun defaultProviderView(agentId: String): SessionProviderView? {
        val boundList = boundProviders(agentId)
        if (boundList.isEmpty()) return null

        fun pickFrom(bound: HostModel.BoundProvider, preferredModel: String?): SessionProviderView? {
            val model = preferredModel?.takeIf { it.isNotBlank() }
                ?: bound.mainModel.takeIf { it.isNotBlank() }
                ?: bound.provider.models.firstOrNull { it.enabled && it.missingUpstream != true }?.id
                ?: bound.provider.models.firstOrNull { it.enabled }?.id
                ?: bound.provider.models.firstOrNull()?.id
                ?: return null
            return SessionProviderView(
                providerId = bound.provider.id,
                model = model,
                protocol = bound.protocol,
            )
        }

        val selection = agentProviderConfig(agentId).defaultSelection
        if (selection != null && selection.isProvider) {
            val matched = selection.providerId?.let { id -> boundList.firstOrNull { it.provider.id == id } }
            if (matched != null) {
                pickFrom(matched, selection.model)?.let { return it }
            }
        }

        if (isOfficialDisabled(agentId)) {
            for (bound in boundList) {
                pickFrom(bound, null)?.let { return it }
            }
        }
        return null
    }

    /** An agent's options as they show while [provider] serves its model. */
    fun served(
        options: List<ConfigOption>,
        provider: SessionProviderView?,
        agentId: String,
        picks: Map<String, ConfigValue>,
    ): List<ConfigOption> = options.served(
        by = provider,
        agentId = agentId,
        record = providers.firstOrNull { it.id == provider?.providerId },
        levels = agentOptions.firstOrNull { it.agentId == agentId }?.levels,
        picks = picks,
    )

    /** True when the host refused this device because its Kettu desktop version must be updated. */
    val needsKettuUpdate: Boolean
        get() = closingReason == ClosingReason.UPDATE_HOST && linkVisual != HostLinkVisual.Online

    /** Active non-archived Bot work sessions waiting for user approval or input. */
    val waitingBotWorkSessions: List<SessionSummary> by lazy(LazyThreadSafetyMode.PUBLICATION) {
        sessions.filter {
            it.isBotWork &&
                it.prepared == null &&
                !isSessionArchived(it.id) &&
                (it.permissionCount > 0 || it.attention == SessionAttention.PERMISSION)
        }
    }

    /** Active non-archived Bot main sessions waiting for user approval or input. */
    val waitingBotMainSessions: List<SessionSummary> by lazy(LazyThreadSafetyMode.PUBLICATION) {
        sessions.filter {
            it.isBotMain &&
                it.prepared == null &&
                !isSessionArchived(it.id) &&
                (it.permissionCount > 0 || it.attention == SessionAttention.PERMISSION)
        }
    }

    /** Number of active waiting Bot work sessions owned by [botId] on this host. */
    fun waitingBotWorkCount(botId: String): Int =
        waitingBotWorkSessions.count { it.bot?.botId == botId }

    /**
     * Count of non-archived sessions waiting for user permission on this host, optionally
     * scoped to a single project or to No project (scratch) sessions.
     */
    fun cachedPermissionCount(inProject: String? = null, noProjectOnly: Boolean = false): Int =
        sessions.count { s ->
            s.prepared == null &&
                !isSessionArchived(s.id) &&
                (s.permissionCount > 0 || s.attention == SessionAttention.PERMISSION) &&
                when {
                    noProjectOnly -> s.scratch
                    inProject != null -> !s.scratch && s.projectPath == inProject
                    else -> true
                }
        }
    /** 主机最近一次上报的更新状态。 */
    val updateStatus: HostUpdateStatus?
        get() = updateTracker.status

    /** 正在提交中的远程更新操作（用于点击瞬间提供加载反馈）。 */
    val pendingUpdateAction: HostUpdateTracker.PendingAction?
        get() = updateTracker.pendingAction

    /** 重启安装更新期间的跨断连会话。 */
    val updateRestartSession: HostUpdateTracker.RestartSession?
        get() = updateTracker.restartSession

    /** 重启重连后确认版本号升级的一次性完成提示。 */
    val completedUpdate: HostUpdateTracker.CompletedUpdate?
        get() = updateTracker.completedUpdate

    /** 当前是否正处于更新重启安装流程中。 */
    val isRestartingForUpdate: Boolean
        get() = updateTracker.isRestarting

    /** 当前是否处于尚未超时的更新重启安装流程中（超时后恢复常规断连判定）。 */
    fun isActivelyRestartingForUpdate(nowMs: Long = System.currentTimeMillis()): Boolean =
        updateTracker.isRestarting && !updateTracker.isRestartTimedOut(nowMs)

    /** 主机是否支持新版远程更新生命周期与时机确认协议（旧版主机回退本地兼容逻辑）。 */
    val supportsRemoteUpdateFlow: Boolean
        get() = hostDetails?.remoteUpdateFlow == true || updateStatus?.phase != null

    /** 主机当前展示版本号（优先取最新 `host.info` 或 `updates.status` 返回值）。 */
    val effectiveVersion: String?
        get() = hostDetails?.version ?: updateStatus?.current ?: version

    /** 对外展示的连接状态灯：更新重启预期断连期间柔和展示为重连中，不误报红色失败或离线。 */
    fun effectiveLinkVisual(nowMs: Long = System.currentTimeMillis()): HostLinkVisual =
        if (linkVisual != HostLinkVisual.Online && isActivelyRestartingForUpdate(nowMs)) {
            HostLinkVisual.Reconnecting
        } else {
            linkVisual
        }

    /** 电脑列表与仪表盘管理入口展示的 Kettu 更新实时徽标。 */
    fun updateBadge(): HostUpdateBadge? {
        if (isRestartingForUpdate) {
            return HostUpdateBadge(KettuStrings.t("Restarting…"), HostUpdateBadge.Tone.Blue)
        }
        val status = updateStatus ?: return updateReadyVersion?.takeIf { it.isNotBlank() }?.let {
            HostUpdateBadge(KettuStrings.t("Update ready"), HostUpdateBadge.Tone.Blue)
        }
        val readyNotDismissed = (status.state as? HostUpdateStatus.State.Ready)
            ?.let { it.version.isNotEmpty() && status.dismissed != it.version } == true
        val availableNotDismissed = (status.state as? HostUpdateStatus.State.Available)
            ?.let { it.version.isNotEmpty() && status.dismissed != it.version } == true
        return when (status.effectivePhase) {
            HostUpdateStatus.Phase.AwaitingHostConfirmation ->
                HostUpdateBadge(KettuStrings.t("Confirm on computer"), HostUpdateBadge.Tone.Fox)
            HostUpdateStatus.Phase.AwaitingConfirmation ->
                HostUpdateBadge(KettuStrings.t("Confirm update"), HostUpdateBadge.Tone.Fox)
            HostUpdateStatus.Phase.WaitingForIdle ->
                HostUpdateBadge(KettuStrings.t("Waiting to restart"), HostUpdateBadge.Tone.Blue)
            HostUpdateStatus.Phase.Downloading ->
                HostUpdateBadge(KettuStrings.t("Downloading"), HostUpdateBadge.Tone.Blue)
            HostUpdateStatus.Phase.Accepted, HostUpdateStatus.Phase.Moving ->
                HostUpdateBadge(KettuStrings.t("Updating…"), HostUpdateBadge.Tone.Blue)
            HostUpdateStatus.Phase.Ready ->
                if (readyNotDismissed) HostUpdateBadge(KettuStrings.t("Update ready"), HostUpdateBadge.Tone.Blue) else null
            HostUpdateStatus.Phase.Available ->
                if (availableNotDismissed) HostUpdateBadge(KettuStrings.t("Update"), HostUpdateBadge.Tone.Blue) else null
            else -> when {
                readyNotDismissed -> HostUpdateBadge(KettuStrings.t("Update ready"), HostUpdateBadge.Tone.Blue)
                availableNotDismissed -> HostUpdateBadge(KettuStrings.t("Update"), HostUpdateBadge.Tone.Blue)
                else -> null
            }
        }
    }
    /** 当前快照下的会话 ID 索引表，用于高效递归检测祖先归档状态。 */
    private val sessionsById: Map<String, SessionSummary> by lazy(LazyThreadSafetyMode.PUBLICATION) {
        sessions.associateBy { it.id }
    }

    /** The sub-agents of each session, for the count that is the same on every page. */
    val subagents: SubagentIndex by lazy(LazyThreadSafetyMode.PUBLICATION) { SubagentIndex(sessions) }

    /** The dot of an agent that was added more than once; null for any other. */
    fun agentColor(agentId: String?): String? = agents.firstOrNull { it.id == agentId }?.color

    /** 按 ID 以 O(1) 查找当前快照内的会话摘要。 */
    fun session(sessionId: String): SessionSummary? = sessionsById[sessionId]

    /** 判断指定会话自身或其任一祖先是否已归档（桌面端整树归档仅在父会话记录 `archivedAt`）。 */
    fun isSessionArchived(sessionId: String): Boolean =
        isSessionArchived(sessionsById, sessionId)

    /** 默认会话列表展示的顶层未归档会话（排除已归档、祖先已归档、预热会话及 Routine/Task）。 */
    val visibleSessions: List<SessionSummary> by lazy(LazyThreadSafetyMode.PUBLICATION) {
        filterVisibleSessions(sessionsById)
    }

    /** 全部活跃的用户发起会话（包含未随父归档的子会话，排除预热会话与 Subagent/Routine/Task）。 */
    val activeUserSessions: List<SessionSummary> by lazy(LazyThreadSafetyMode.PUBLICATION) {
        filterActiveUserSessions(sessionsById)
    }

    /** 归档会话页展示的会话列表（按归档时间降序，排除 Subagent 与随父一并隐藏的子会话）。 */
    val archivedSessions: List<SessionSummary> by lazy(LazyThreadSafetyMode.PUBLICATION) {
        filterArchivedSessions(sessionsById)
    }

    /** 处于活跃等待用户回答的请求总数（排除自身或祖先已归档及预热会话）。 */
    val waitingCount: Int by lazy(LazyThreadSafetyMode.PUBLICATION) {
        var total = 0
        for (s in sessions) {
            if (s.prepared == null && !isSessionArchived(s.id)) {
                total += s.permissionCount
            }
        }
        total
    }

    /** 正在运行（且不含等你的）活跃会话数（排除自身或祖先已归档及预热会话）。 */
    val runningCount: Int by lazy(LazyThreadSafetyMode.PUBLICATION) {
        var count = 0
        for (s in sessions) {
            if (s.work == SessionWork.Running && s.permissionCount == 0 && s.prepared == null && !isSessionArchived(s.id)) {
                count++
            }
        }
        count
    }

    /** Sessions whose turn is open, also when it only waits on background tasks: an update would cut them off. */
    val openTurnCount: Int
        get() = sessions.count {
            it.status.isRunning && it.permissionCount == 0 && it.prepared == null && !isSessionArchived(it.id)
        }

    /** 当前是否正在经由直连接入。 */
    val isDirectReach: Boolean
        get() = reach is HostReach.Direct

    /**
     * Formats the detailed host connection subtitle using the active UI locale and verified signed
     * relay [regionSnapshot].
     */
    fun displayReachLabel(
        regionSnapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
        main: String = Relay.MAIN,
    ): String = RelayDisplay.formatHostReachLabel(
        hostUi = this,
        snapshot = regionSnapshot,
        main = main,
    )

    /**
     * Formats the compact host connection label for You -> Computers and Connection -> Each computer
     * now, resolving signed relay regions (including pinned bare-IP nodes) by localized region name.
     */
    fun displayConnectionShort(
        regionSnapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
        main: String = Relay.MAIN,
    ): String = RelayDisplay.formatHostReachShort(
        hostUi = this,
        snapshot = regionSnapshot,
        main = main,
    )

    /** [connectionEpoch] while online, else null: changes each time the computer comes online. */
    val onlineEpoch: Long?
        get() = connectionEpoch.takeIf { linkVisual == HostLinkVisual.Online }

    /** Whether tapping Retry can attempt a reconnection (false while online or permanently forgotten). */
    val canRetry: Boolean
        get() = linkVisual != HostLinkVisual.Online && closingReason?.forgetsDevice != true

    /**
     * Produces a clear, specific explanation when the computer is offline or reconnection fails.
     */
    fun displayNotice(): String? {
        if (linkVisual != HostLinkVisual.Online && isActivelyRestartingForUpdate()) {
            return KettuStrings.t("Restarting to install update…")
        }
        when (closingReason) {
            ClosingReason.REMOVED -> return KettuStrings.t("Removed on this computer")
            ClosingReason.REJECTED -> return KettuStrings.t("Pairing was declined on this computer")
            ClosingReason.UPDATE_CLIENT -> return KettuStrings.t("Update Kettu on this device to connect")
            ClosingReason.UPDATE_HOST -> return KettuStrings.t("Update Kettu on this computer to connect")
            ClosingReason.REMOTE_OFF -> return KettuStrings.t("Remote access is off on this computer")
            ClosingReason.OTHER_ACCOUNT -> return KettuStrings.t("Signed in to another Kettu account")
            ClosingReason.STOPPING -> return KettuStrings.t("Kettu is restarting on this computer")
            ClosingReason.UNAVAILABLE -> return KettuStrings.t("Kettu on this computer is temporarily unavailable")
            ClosingReason.INVALID -> return KettuStrings.t("Connection rejected by this computer")
            null -> Unit
        }
        val ownName = ownRelayName
        when (failureReason) {
            ConnectionFailure.TOKEN_REFRESH_FAILED ->
                return KettuStrings.t("Couldn't refresh account session. Check your network and try again.")
            ConnectionFailure.RELAY_DISABLED ->
                return KettuStrings.t("Kettu relay is off. Connect to the same network or turn Relay back on.")
            ConnectionFailure.RELAY_TOO_MANY ->
                return KettuStrings.t("Too many active connections on the relay. Try again shortly.")
            ConnectionFailure.RELAY_TIMEOUT ->
                return KettuStrings.t("Relay connection timed out. Check your network and try again.")
            ConnectionFailure.TLS_PIN_MISMATCH ->
                return if (ownName != null) {
                    KettuStrings.tf("Certificate fingerprint mismatch for %@", ownName)
                } else {
                    KettuStrings.t("Relay certificate fingerprint mismatch")
                }
            ConnectionFailure.HANDSHAKE_REFUSED ->
                return KettuStrings.t("Handshake refused by this computer. Pair this device again if it was reset.")
            ConnectionFailure.WELCOME_TIMEOUT ->
                return KettuStrings.t("Connection dropped before this computer responded")
            ConnectionFailure.DIRECT_UNREACHABLE ->
                return KettuStrings.t("Can't reach this computer on your local network")
            ConnectionFailure.NO_ROUTES ->
                return KettuStrings.t("No network address or relay saved for this computer")
            ConnectionFailure.RELAY_UNREACHABLE, null -> Unit
        }
        val problem = missedProblem ?: (reach as? HostReach.Missed)?.relay
        if (!officialRelayActive && ownName != null) {
            return when (problem) {
                RelayProblem.HOST_OFFLINE -> KettuStrings.tf("This computer isn't connected to %@", ownName)
                RelayProblem.UNREACHABLE, RelayProblem.WRONG_ACCOUNT, RelayProblem.SIGNED_OUT ->
                    KettuStrings.tf("Can't reach %@", ownName)
                null -> if (linkVisual == HostLinkVisual.Offline) {
                    KettuStrings.tf("This computer isn't connected to %@", ownName)
                } else {
                    null
                }
            }
        }
        return when (problem) {
            RelayProblem.SIGNED_OUT -> KettuStrings.t("Sign in to connect away from your network")
            RelayProblem.WRONG_ACCOUNT -> KettuStrings.t("Signed in to another Kettu account")
            RelayProblem.HOST_OFFLINE -> KettuStrings.t("This computer isn't signed in to the relay")
            RelayProblem.UNREACHABLE -> KettuStrings.t("Can't reach the relay")
            null -> null
        }
    }
}

/**
 * 单台 Kettu 主机的运行时控制器（1:1 复刻 iOS HostModel.swift）。
 * 封装加密通道 `RemoteChannel`（或测试 `FixtureChannel`）、`HostClient`、离线缓存、会话状态池与实时负载轮询。
 */
@Stable
class HostModel(
    val knownHost: KnownHost,
    val channel: HostChannel,
    private val deviceCache: DeviceCache?,
    var app: AppModel? = null,
    internal val dispatcher: CoroutineDispatcher = Dispatchers.Main.immediate,
    private val drafts: DraftStore? = null,
    private val nowMs: () -> Long = { System.currentTimeMillis() },
    /** 持续在线期间回前台跳过冗余全量刷新的保鲜窗口（毫秒，默认 5 分钟）。 */
    private val foregroundRefreshIntervalMs: Long = FOREGROUND_REFRESH_STALE_MS,
    /** 测试注入的设备 ID 覆盖值（真实运行环境自动取 `remote?.ownDeviceId`）。 */
    private val deviceIdOverride: String? = null,
    /** Optional global toast sink used in tests when [app] is null. */
    private val onToast: ((String) -> Unit)? = null,
) {
    companion object {
        internal const val FOREGROUND_REFRESH_STALE_MS = 5 * 60_000L
        internal const val MAX_RETAINED_SESSION_MODELS = 6
        internal const val MAX_RESIDENT_OFFSCREEN_THREADS = 4
        internal const val STALE_SESSION_TTL_MS = 3 * 60_000L
        private const val MAX_SESSION_READ_ANCHORS = 48
        private const val NOTIFICATION_RECONNECT_WAIT_MS = 5_000L
        /** Bounded backoff schedule (ms) for retrying domains that stay conflicted across concurrent live events. */
        internal val CONFLICT_RETRY_BACKOFF_MS = longArrayOf(500L, 1_000L, 2_000L)

        private fun isExpectedRestartDisconnect(error: HostRpcException): Boolean =
            error.code == "offline" || error.code == "host_restarted"
    }

    val id: String = knownHost.id
    /** Test-only override for [AppModel.fileEditorDrafts] when [app] is null. */
    internal var fileEditorDraftsOverride: FileEditorDraftStore? = null
    /** 按 HostUiState 引用精确命中的单槽首页树与项目派生缓存，供首页、顶栏与弹窗共享复用。 */
    @Volatile
    internal var homeDerivedCache: Any? = null
    /** Retained per-host Marketplace UI state and fetched list caches across detail navigation. */
    internal val marketplaceState = MarketplaceStateHolder()
    /** Shared per-host reactive cache of `sessions.outputs` for Overview, Home, and top-bar badges. */
    internal val sessionOutputsCache = SessionOutputsCache(nowMs = nowMs)
    val sessionOutputs: StateFlow<Map<String, SessionOutputs>> get() = sessionOutputsCache.outputs
    val remote: RemoteChannel? = channel as? RemoteChannel
    val client = HostClient(channel, nowMs, ::learnClock)

    /** The connection the computer's clock was last read, or asked for, in. */
    private val clockEpoch = AtomicLong(-1L)

    /** Every change to a model provider goes through here, from whichever page. */
    val providerSaves = ProviderSaves(client)
    val terminals = TerminalClient(channel)
    val devices = MobileDeviceClient(channel)
    val remoteDesktop = RemoteDesktopClient(channel)

    private val scope = CoroutineScope(SupervisorJob() + dispatcher)
    /** Parent job inherited by child [SessionModel] scopes so stopping the host cancels them automatically. */
    internal val scopeJob: Job?
        get() = scope.coroutineContext[Job]
    val botScreens = BotScreens(client, scope)
    /** Sends from places that keep no draft, each message once. */
    val sendOnce = SendOnce(client, scope)
    val deviceListWatcher = MobileDeviceListWatcher(devices, scope)
    val sessionWatches = SessionWatchCoordinator(client, scope)
    private val hostCache = HostCache()
    private val browserTabsTracker = SessionBrowserTabsTracker()
    private val gitHubIssueCache = LinkedHashMap<String, IssueLookup>()
    private val sessionModels = LinkedHashMap<String, SessionModel>()
    private val sessionReadAnchors = object : LinkedHashMap<String, SessionReadAnchor>(32, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, SessionReadAnchor>?): Boolean =
            size > MAX_SESSION_READ_ANCHORS
    }
    private val botComposers = HashMap<String, BotComposerController>()
    /** What the rows of sub-agents and sub-sessions show beyond the session list. */
    val subagentReads = SubagentReads(
        client = client,
        scope = scope,
        state = { _state.value },
        openView = { sessionModels[it]?.state?.value?.sessionView },
    )
    private val shownSessionIds = LinkedHashSet<String>()
    private var lastReportedShownIds: List<String>? = null
    private var isAppForeground = true
    private val refreshMutex = Mutex()
    private var refreshJob: Job? = null
    private var refreshPending = false
    private var updateAdminRefreshJob: Job? = null
    private val daemonBackfillMutex = Mutex()
    private var daemonBackfillJob: Job? = null
    private var daemonBackfillAttempts = 0
    private var daemonBackfillLimitHit = false
    private val routineUpdateLock = Any()
    private val routineUpdateTails = HashMap<String, Job>()
    private data class GitWatchKey(
        val projectPath: String,
        val watcher: String?,
    )
    private val gitWatchLock = Any()
    private val gitWatchTails = HashMap<GitWatchKey, Job>()
    private enum class ListDomain {
        SESSIONS,
        PROJECTS,
        AGENTS,
        OPTIONS,
        TASKS,
        BOTS,
    }

    private class ConcurrentEventBuffer(
        val trackedDomains: Set<ListDomain>,
    ) {
        val eventsByDomain: EnumMap<ListDomain, MutableList<HostEventMessage>> =
            EnumMap(ListDomain::class.java)
    }

    private val listRevisionLock = Any()
    private val domainEventRevisions = LongArray(ListDomain.entries.size)
    private var providersRevision = 0L
    private var agentProvidersRevision = 0L
    private var activeEventBuffer: ConcurrentEventBuffer? = null
    /** Monotonic change counters used to guard snapshot-to-summary reconciliation against newer live events. */
    private var sessionSummaryChangeSeq = 0L
    private var sessionsBaselineChangeSeq = 0L
    private val sessionSummaryMutationSeqById = HashMap<String, Long>()
    private val conflictRetryLock = Any()
    private var conflictRetryJob: Job? = null
    private val refreshResetGeneration = AtomicLong(0L)
    /** Incremented on Resync or non-resumed reconnect so an in-flight sessions.list does not mark catch-up done. */
    private val sessionsSyncEpoch = AtomicLong(0L)
    /** True until a baseline sessions.list/delta sync completes after startup, reconnect, or Resync. */
    @Volatile
    private var sessionsNeedsBaselineSync = true
    /** True after startup, disconnect, or Resync until Bot-reply reconnect catch-up has run. */
    @Volatile
    private var pendingBotReplyCatchUp = true
    private var resumedCatchUpJob: Job? = null
    private val pendingConflictDomains: EnumSet<ListDomain> = EnumSet.noneOf(ListDomain::class.java)
    private var pendingConflictResetGen = 0L
    private var conflictRetryAttempt = 0
    private var refreshCycleHasSuccess = false
    /** 已同步到的主机 `sessions.list` 修订号（支持 `session-list-delta` 时用于增量拉取；清空/移除时重置为 null）。 */
    internal var sessionsRevision: Long? = null
        private set
    private var hasLiveLists = false
    private var hasLiveTasks = false
    @Volatile
    private var hasLiveAgents = false
    private var lastListsSyncAtMs = 0L
    /** 最近一次收到远端全量刷新或列表类实时事件的时间戳（毫秒），独立于前台全量刷新保鲜窗口。 */
    private var lastLiveSignalAtMs = 0L
    private var stayedOnlineSinceSync = false
    private var resuming = false
    private var loadWatchCount = 0
    private var loadRenewJob: Job? = null
    private data class PendingSessionDeleteDrafts(
        val token: Double,
        val sessionIds: Set<String>,
    )

    private var savesDrafts = true
    private val pendingDeleteLock = Any()
    private var lastDeleteToken = 0.0
    private val pendingSessionDeleteDrafts = HashMap<String, PendingSessionDeleteDrafts>()
    private var notificationChoices: NotificationChoices? = null
    private var notificationChoicesPreloadJob: Job? = null
    /** Target key (`hostId\nagentId\nprojectPath`) associated with the held prepared session. */
    private var preparedKey: String? = null
    /** Reference counts of screens currently claiming a prepared session per target key. */
    private val preparedClaims = HashMap<String, Int>()
    private val taskSessionsInFlight = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
    private val taskSessionsLoadedKeys = java.util.concurrent.ConcurrentHashMap<String, String>()

    /** Callback notified whenever a fresh [HostUpdateStatus] arrives, used by fleet updates. */
    @Volatile
    var onUpdateStatusChanged: ((HostUpdateStatus) -> Unit)? = null

    /** Optional hook invoked after a connect/reconnect baseline sync finishes (tests override [app]). */
    @Volatile
    internal var onBotRepliesBaselineSynced: ((HostModel) -> Unit)? = null

    /** Optional hook invoked when a live [SessionSummary] update arrives while synced (tests override [app]). */
    @Volatile
    internal var onLiveSessionSummary: ((HostModel, SessionSummary) -> Unit)? = null

    /** 本设备在当前主机上的稳定设备标识（由设备静态公钥派生，非远程通道时为 null）。 */
    internal val ownDeviceId: String?
        get() = deviceIdOverride ?: remote?.ownDeviceId

    /** 最新已知主机信息（随远程通道 welcome 与运行时 relay/改名事件实时更新，替代静态构造入参）。 */
    val currentKnownHost: KnownHost
        get() = remote?.host ?: knownHost

    /** Relay host ID used for matching multi-host discovery pairing groups, or null if direct-only. */
    val relayId: String?
        get() = currentKnownHost.relay?.id

    private fun currentRelayMain(): String =
        app?.regions?.main ?: Relay.MAIN

    private fun isOfficialOrigin(
        origin: String,
        main: String = currentRelayMain(),
        snapshot: RelayRegionService.Snapshot = currentRegionSnapshot(),
    ): Boolean {
        val normalized = Relay.origin(origin) ?: origin
        if (Relay.isTrusted(normalized, main)) return true
        if (app?.regions?.isOfficialOrigin(normalized) == true) return true
        return snapshot.isKnownOrigin(normalized)
    }

    private fun usesOfficialRelay(
        relay: HostRelay?,
        main: String,
        snapshot: RelayRegionService.Snapshot = currentRegionSnapshot(),
    ): Boolean =
        relay != null && relay.hasCloudRelays(main) { isOfficialOrigin(it, main, snapshot) }

    /** All owner-hosted relay endpoints configured on this computer (0..5). */
    val ownRelayEndpoints: List<OwnRelayEndpoint>
        get() {
            val main = currentRelayMain()
            return currentKnownHost.relay?.ownEndpoints(main) { isOfficialOrigin(it, main) } ?: emptyList()
        }

    /** Primary owner-hosted relay endpoint configured on this computer, if any. */
    val ownRelayEndpoint: OwnRelayEndpoint?
        get() = ownRelayEndpoints.firstOrNull()

    /** True when this host uses owner-hosted relays exclusively (no cloud relay URLs or groups). */
    val isOwnRelay: Boolean
        get() {
            val main = currentRelayMain()
            return currentKnownHost.relay?.isOwn(main) { isOfficialOrigin(it, main) } == true
        }

    private val initialOwnEndpoints: List<OwnRelayEndpoint> = ownRelayEndpoints
    private val initialOwnEndpoint: OwnRelayEndpoint? = initialOwnEndpoints.firstOrNull()
    private val initialOwnOrigin: String? = initialOwnEndpoint?.url
    private val initialUsesKettu: Boolean = usesOfficialRelay(currentKnownHost.relay, currentRelayMain())

    private fun computeOfficialRelayActive(usesKettu: Boolean): Boolean {
        val currentApp = app ?: return usesKettu
        val signedIn = currentApp.account.status.value is sh.kettu.kit.account.AccountStatus.SignedIn
        val ui = currentApp.state.value
        return usesKettu && signedIn && !ui.localMode && ui.relayEnabled
    }

    /** Updates this computer's per-host relay route preference (auto, own, or official). */
    fun setRelayRoutePreference(preference: HostRelayPreference) {
        _state.update { it.copy(relayRoutePreference = preference) }
        remote?.setRelayRoutePreference(preference)
    }

    /** Updates this host's device-local display name alias (survives reconnects, re-pairing, and account sign-in). */
    fun updateLocalDisplayName(alias: String?) {
        val ch = remote
        if (ch != null) {
            ch.setDisplayName(alias)
        } else {
            val nextName = KnownHost.normalizeHostDisplayName(alias) ?: knownHost.name
            _state.update { it.copy(name = nextName) }
        }
    }

    /** Adopts a custom phone name into the device-local `chosenDeviceName` if still unset. */
    fun adoptLocalDeviceNameIfUnset(name: String) {
        app?.adoptDeviceNameIfUnset(name)
    }

    /** Recomputes effective official-relay eligibility when account sign-in or device relay settings change. */
    fun refreshRelayPolicy() {
        val snapshot = currentRegionSnapshot()
        val main = currentRelayMain()
        _state.update { cur ->
            val active = computeOfficialRelayActive(cur.usesKettuRelay)
            if (cur.officialRelayActive == active) return@update cur
            val updated = cur.copy(officialRelayActive = active)
            updated.copy(reachLabel = updated.displayReachLabel(snapshot, main))
        }
    }

    private val _state = MutableStateFlow(
        HostUiState(
            id = knownHost.id,
            name = currentKnownHost.effectiveName,
            platform = currentKnownHost.platform,
            version = currentKnownHost.version,
            deviceName = currentKnownHost.deviceName,
            accountId = currentKnownHost.accountId,
            linkVisual = if (remote == null) HostLinkVisual.Online else HostLinkVisual.Connecting,
            reach = remote?.reachState?.value,
            reachLabel = if (remote == null) KettuStrings.t("LAN") else "",
            ownRelay = initialOwnOrigin,
            ownRelayName = initialOwnOrigin?.let { OwnRelay.name(it) },
            ownRelayPinned = !initialOwnEndpoint?.pin.isNullOrBlank(),
            ownRelays = initialOwnEndpoints,
            relayGroups = currentKnownHost.relay?.groups,
            relayPolicy = currentKnownHost.relay?.policy,
            usesKettuRelay = initialUsesKettu,
            officialRelayActive = computeOfficialRelayActive(initialUsesKettu),
            relayRoutePreference = currentKnownHost.relayRoutePreference,
            directAddresses = currentKnownHost.addresses,
        ),
    )
    val state: StateFlow<HostUiState> = _state.asStateFlow()

    private val _terminalsRestarted = MutableSharedFlow<List<String>>(
        replay = 0,
        extraBufferCapacity = 64,
        onBufferOverflow = BufferOverflow.DROP_OLDEST,
    )
    /** Emits affected terminal IDs whenever the host sends `terminals.restarted`. */
    val terminalsRestarted: SharedFlow<List<String>> = _terminalsRestarted.asSharedFlow()

    /** Answers to this computer's requests, the same whether given in a session, on Home or on a notification. */
    val answers = RequestAnswerer(
        client = client,
        scope = scope,
        mayAllow = { app?.lock?.mayAllow() ?: true },
        computerName = { _state.value.name },
        answered = { sessionId -> app?.notifications?.cancelForSession(id, sessionId) },
        changed = { sessionId, answers -> sessionModels[sessionId]?.applyAnswers(answers) },
        gone = { sessionId -> app?.onRequestGone(this, sessionId) },
    )

    val isOnline: Boolean
        get() = _state.value.linkVisual == HostLinkVisual.Online

    /**
     * Whether this host is currently in a failed/offline state that can benefit from official
     * same-account relay discovery auto-heal (explicitly excluding `Online`, `Connecting`, and
     * `Reconnecting` so cold-start dials are never disrupted).
     */
    internal fun needsOfflineAutoHeal(): Boolean {
        val st = _state.value
        if (currentKnownHost.wasRemoved || !st.usesKettuRelay) return false
        if (st.closingReason?.forgetsDevice == true) return false
        return when (st.linkVisual) {
            HostLinkVisual.Offline -> true
            HostLinkVisual.Failed -> st.closingReason == null &&
                st.missedProblem != RelayProblem.SIGNED_OUT &&
                st.missedProblem != RelayProblem.WRONG_ACCOUNT &&
                st.failureReason != ConnectionFailure.RELAY_DISABLED
            HostLinkVisual.Online,
            HostLinkVisual.Connecting,
            HostLinkVisual.Reconnecting,
            -> false
        }
    }

    /** Records externally fetched [SessionOutputs] into this host's shared reactive cache. */
    internal fun recordSessionOutputs(
        sessionId: String,
        outputs: SessionOutputs,
        sessionUpdatedAt: Double = _state.value.session(sessionId)?.updatedAt ?: Double.NaN,
    ) {
        sessionOutputsCache.put(sessionId, outputs, sessionUpdatedAt)
    }

    /**
     * Ensures [SessionOutputs] for [sessionId] is loaded into [sessionOutputs] when online and stale
     * (or when [force] is true), coalescing concurrent calls on this host's coroutine scope.
     */
    internal suspend fun fetchSessionOutputsIfNeeded(
        sessionId: String,
        sessionUpdatedAt: Double,
        force: Boolean = false,
        maxAgeMs: Long? = null,
    ): SessionOutputs? {
        if (!isOnline) return sessionOutputsCache.outputs.value[sessionId]
        return sessionOutputsCache.fetchIfNeeded(
            sessionId = sessionId,
            sessionUpdatedAt = sessionUpdatedAt,
            force = force,
            maxAgeMs = maxAgeMs,
            scope = scope,
        ) {
            client.sessionOutputs(sessionId)
        }
    }

    /** 本主机是否已完成至少一次远端在线列表同步（用于区分冷启动磁盘离线缓存与实时权威快照）。 */
    val hasLiveListsSnapshot: Boolean
        get() = hasLiveLists

    /** 最近一次收到本主机实时同步或列表变更事件的时间戳（毫秒）；尚未实时同步时为 0。 */
    val lastLiveSyncTimestampMs: Long
        get() = maxOf(lastListsSyncAtMs, lastLiveSignalAtMs)

    private val botAvatarCache = java.util.concurrent.ConcurrentHashMap<String, String>()

    /** Cached fixed-name avatars to re-read once per connection while still showing the kept copy. */
    private val staleBotAvatars: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()

    private val botAvatarReads = java.util.concurrent.ConcurrentHashMap<String, Mutex>()

    private val botAvatarGenerations = java.util.concurrent.ConcurrentHashMap<String, Int>()

    private val _botAvatarVersions = MutableStateFlow<Map<String, Int>>(emptyMap())
    internal val botAvatarVersions: StateFlow<Map<String, Int>> = _botAvatarVersions.asStateFlow()

    init {
        loadFromOfflineCache()
        observeHostEvents()
        observeRegionSnapshot()
        if (remote != null) {
            observeRemote(remote)
        } else {
            botScreens.reconnected()
            deviceListWatcher.reconnected()
            sessionWatches.reconnected()
            scheduleRefresh()
            scheduleUpdateAdminRefresh()
            app?.onHostConnectedForPairing(this)
            app?.onHostConnectedForThemes(this)
        }
    }

    private fun currentRegionSnapshot(): RelayRegionService.Snapshot =
        app?.regionSnapshot?.value ?: RelayRegionService.Snapshot()

    private fun observeRegionSnapshot() {
        val snapshotFlow = app?.regionSnapshot ?: return
        scope.launch {
            snapshotFlow.collect { snapshot ->
                val main = currentRelayMain()
                val hostRelay = currentKnownHost.relay
                val ownEndpoints = hostRelay?.ownEndpoints(main) { isOfficialOrigin(it, main, snapshot) } ?: emptyList()
                val ownEndpoint = ownEndpoints.firstOrNull()
                val ownOrigin = ownEndpoint?.url
                val usesOfficial = usesOfficialRelay(hostRelay, main, snapshot)
                _state.update { cur ->
                    val updated = cur.copy(
                        ownRelay = ownOrigin,
                        ownRelayName = ownOrigin?.let { OwnRelay.name(it) },
                        ownRelayPinned = !ownEndpoint?.pin.isNullOrBlank(),
                        ownRelays = ownEndpoints,
                        relayGroups = hostRelay?.groups,
                        relayPolicy = hostRelay?.policy,
                        usesKettuRelay = usesOfficial,
                        officialRelayActive = computeOfficialRelayActive(usesOfficial),
                    )
                    val nextLabel = updated.displayReachLabel(snapshot, main)
                    val withLabel = updated.copy(reachLabel = nextLabel)
                    if (withLabel == cur) cur else withLabel
                }
            }
        }
    }

    private fun loadFromOfflineCache() {
        val cached = deviceCache?.lists(id) ?: return
        hostCache.loadCached(cached)
        publishCache()
    }

    /**
     * 应用返回前台时触发：恢复底层通道前台保活并重新上报在屏会话；
     * 若连接一直在线未中断且列表数据仍在保鲜窗口内（且未要求强制校准流体云），则跳过冗余的全量刷新。
     */
    fun onEnterForeground(forceRefresh: Boolean = false) {
        isAppForeground = true
        remote?.setForeground(true)
        syncShownSessions()
        if (!isOnline) return
        val stale = forceRefresh ||
            !hasLiveLists ||
            !stayedOnlineSinceSync ||
            nowMs() - lastListsSyncAtMs >= foregroundRefreshIntervalMs
        if (stale) {
            scheduleRefresh()
        }
        sessionModels.values.toList().forEach { model ->
            runCatching { model.onHostResumed() }
        }
        if (_state.value.updateStatus != null || _state.value.isRestartingForUpdate) {
            scope.launch { refreshUpdateStatus() }
        }
    }

    /**
     * Fast-probes the transport when the Activity resumes without having gone through a full
     * ProcessLifecycleOwner background cycle (e.g. screen unlock, quick app switch, or split-screen).
     */
    fun onActivityResumed() {
        isAppForeground = true
        remote?.probeOnResume()
        if (isOnline) {
            syncShownSessions()
            sessionModels.values.toList().forEach { model ->
                runCatching { model.onHostResumed() }
            }
        }
    }

    /** 应用退入后台时触发：切为后台保活节奏、向主机声明当前无在屏会话并裁剪过期会话内存。 */
    fun onEnterBackground() {
        isAppForeground = false
        remote?.setForeground(false)
        syncShownSessions()
        trimOldSessionModels()
    }

    /** Releases off-screen session memory under Android memory pressure while preserving drafts and read anchors. */
    fun trimMemory(aggressive: Boolean) {
        trimOldSessionModels()
        if (aggressive) {
            sessionModels.values.toList().forEach { model ->
                model.releaseThreadIfIdle()
            }
            if (gitHubIssueCache.size > 16) {
                gitHubIssueCache.clear()
            }
        }
    }

    /** Reads the saved reading position anchor for [sessionId], if any. */
    fun readSessionAnchor(sessionId: String): SessionReadAnchor? = synchronized(sessionReadAnchors) {
        sessionReadAnchors[sessionId]
    }

    /** Saves the current reading position anchor for [sessionId]. */
    fun saveSessionAnchor(sessionId: String, anchor: SessionReadAnchor) {
        synchronized(sessionReadAnchors) {
            sessionReadAnchors[sessionId] = anchor
        }
    }

    /** Clears the saved reading position anchor for [sessionId]. */
    fun clearSessionAnchor(sessionId: String) {
        synchronized(sessionReadAnchors) {
            sessionReadAnchors.remove(sessionId)
        }
    }

    /** Enables or disables background auto-reconnect on this host's remote channel while keep-alive is active. */
    fun setBackgroundKeepAlive(enabled: Boolean) {
        remote?.setBackgroundKeepAlive(enabled)
    }

    /** 记录会话进入前台屏幕并去重发送 `sessions.show`，防止空闲 Agent 被主机提前释放。 */
    internal fun onSessionShown(sessionId: String) {
        app?.onSessionSeenForCatchUp(this, sessionId)
        if (shownSessionIds.add(sessionId)) {
            syncShownSessions()
            runCatching { app?.syncWidgetsAndLiveNotifications() }
        }
    }

    /** Returns a snapshot of session IDs currently shown on screen for this host. */
    internal fun shownSessionIdsSnapshot(): Set<String> = shownSessionIds.toSet()

    /** 记录会话离开屏幕，更新 `sessions.show` 并顺带裁剪超限离线线程内存。 */
    internal fun onSessionHidden(sessionId: String) {
        if (shownSessionIds.remove(sessionId)) {
            syncShownSessions()
            runCatching { app?.syncWidgetsAndLiveNotifications() }
        }
        trimOldSessionModels()
    }

    private fun syncShownSessions() {
        if (!isOnline) return
        val desired = if (isAppForeground) shownSessionIds.toList() else emptyList()
        if (desired == lastReportedShownIds) return
        // 首次上线且当前无在屏会话时主机默认为空集合，无需多发一条空列表 RPC
        if (lastReportedShownIds == null && desired.isEmpty()) {
            lastReportedShownIds = emptyList()
            return
        }
        lastReportedShownIds = desired
        scope.launch { runCatching { client.show(desired) } }
    }

    /** 安排一次去重的后台全量刷新（若已有刷新在途则合并为结束后再刷一轮）。 */
    fun scheduleRefresh() {
        if (refreshJob?.isActive == true) {
            refreshPending = true
            return
        }
        refreshJob = scope.launch {
            do {
                refreshPending = false
                refreshAll()
            } while (refreshPending && isActive)
        }
    }

    private fun applyConnectionState(st: ConnectionState, shouldRefreshIfOnline: Boolean) {
        val visual = when (st) {
            is ConnectionState.Online -> HostLinkVisual.Online
            is ConnectionState.Connecting -> HostLinkVisual.Connecting
            is ConnectionState.Reconnecting -> HostLinkVisual.Reconnecting
            is ConnectionState.Failed -> HostLinkVisual.Failed
            is ConnectionState.Offline -> HostLinkVisual.Offline
        }
        val offlineSince = (st as? ConnectionState.Offline)?.sinceMs
        val failedReason = (st as? ConnectionState.Failed)?.reason
        val failedProblem = (st as? ConnectionState.Failed)?.problem
        val failedDetail = (st as? ConnectionState.Failed)?.failure
        // Update session watch subscriptions before emitting Online/connectionEpoch so observers
        // awaiting `sessionWatches.flush(...)` on reconnect always follow the re-sent watch RPC.
        if (st is ConnectionState.Online) {
            if (shouldRefreshIfOnline) {
                sessionWatches.reconnected()
            } else {
                sessionWatches.resumed()
            }
        } else {
            sessionWatches.disconnected()
        }
        _state.update { cur ->
            val nextClosing = when (st) {
                is ConnectionState.Online,
                is ConnectionState.Connecting,
                is ConnectionState.Offline,
                -> null
                is ConnectionState.Failed -> failedReason
                is ConnectionState.Reconnecting -> cur.closingReason
            }
            val nextProblem = when (st) {
                is ConnectionState.Online,
                is ConnectionState.Connecting,
                -> null
                is ConnectionState.Offline -> RelayProblem.HOST_OFFLINE
                is ConnectionState.Failed -> failedProblem
                is ConnectionState.Reconnecting -> cur.missedProblem
            }
            val nextFailure = when (st) {
                is ConnectionState.Online,
                is ConnectionState.Connecting,
                is ConnectionState.Offline,
                -> null
                is ConnectionState.Failed -> failedDetail
                is ConnectionState.Reconnecting -> cur.failureReason
            }
            val nextDisconnectedAt = when (st) {
                is ConnectionState.Online -> null
                is ConnectionState.Reconnecting -> cur.disconnectedAtMs ?: nowMs()
                is ConnectionState.Offline -> offlineSince ?: cur.disconnectedAtMs ?: nowMs()
                is ConnectionState.Connecting,
                is ConnectionState.Failed,
                -> cur.disconnectedAtMs
            }
            val updated = cur.copy(
                linkVisual = visual,
                lastOnlineMs = offlineSince ?: cur.lastOnlineMs,
                disconnectedAtMs = nextDisconnectedAt,
                retryAttempt = if (st is ConnectionState.Online) 0 else cur.retryAttempt,
                retryUntilMs = if (st is ConnectionState.Online) 0L else cur.retryUntilMs,
                closingReason = nextClosing,
                missedProblem = nextProblem,
                failureReason = nextFailure,
            )
            updated.copy(reachLabel = updated.displayReachLabel(currentRegionSnapshot(), currentRelayMain()))
        }
        if (st is ConnectionState.Online) {
            if (shouldRefreshIfOnline) {
                preparedKey = null
                hostCache.clearPrepared()
                browserTabsTracker.resetForConnectionChange()
                markFixedBotAvatarsStale()
                _state.update {
                    it.copy(
                        prepared = null,
                        browserTabsBySession = emptyMap(),
                        sessionViewers = emptyMap(),
                        connectionEpoch = it.connectionEpoch + 1L,
                    )
                }
                lastReportedShownIds = null
                sessionOutputsCache.invalidateStamps()
                botScreens.reconnected()
                deviceListWatcher.reconnected()
                clearUnreadForVisibleBots()
                refreshResetGeneration.incrementAndGet()
                sessionsSyncEpoch.incrementAndGet()
                sessionsNeedsBaselineSync = true
                resumedCatchUpJob?.cancel()
                resumedCatchUpJob = null
                pendingBotReplyCatchUp = true
                clearActiveEventBuffer()
                cancelConflictRetryJob()
                scheduleRefresh()
                scheduleUpdateAdminRefresh()
            } else {
                botScreens.resumed()
                deviceListWatcher.resumed()
                clearUnreadForVisibleBots()
                if (_state.value.updateStatus != null || _state.value.isRestartingForUpdate) {
                    scope.launch { refreshUpdateStatus() }
                }
                if (!_state.value.hostSettingsLoaded) {
                    scope.launch { refreshHostSettings() }
                }
                resumePendingConflictRetryIfNeeded()
                if (pendingBotReplyCatchUp) {
                    resumedCatchUpJob?.cancel()
                    resumedCatchUpJob = scope.launch {
                        // Allow replayed live attention events from the resumed stream to arrive first.
                        delay(1_200L)
                        if (isActive && isOnline && pendingBotReplyCatchUp && !sessionsNeedsBaselineSync && hasLiveLists) {
                            pendingBotReplyCatchUp = false
                            onBotRepliesBaselineSynced?.invoke(this@HostModel)
                                ?: app?.onHostBotRepliesSynced(this@HostModel)
                        }
                    }
                }
            }
            if (shownSessionIds.isNotEmpty() || lastReportedShownIds == null) {
                syncShownSessions()
            }
            sessionModels.values.toList().forEach { model ->
                if (shouldRefreshIfOnline) {
                    runCatching { model.onHostReconnected() }
                } else {
                    runCatching { model.onHostResumed() }
                }
            }
            maybeBackfillDaemonAccount()
            preloadNotificationChoicesIfNeeded()
            app?.onHostConnectedForPairing(this)
            app?.onHostConnectedForThemes(this)
        } else {
            cancelConflictRetryJob()
            resumedCatchUpJob?.cancel()
            resumedCatchUpJob = null
            pendingBotReplyCatchUp = true
            if (st is ConnectionState.Offline || st is ConnectionState.Failed) {
                refreshResetGeneration.incrementAndGet()
                sessionsSyncEpoch.incrementAndGet()
                sessionsNeedsBaselineSync = true
                clearActiveEventBuffer()
            }
            botScreens.disconnected()
            deviceListWatcher.disconnected()
            daemonBackfillJob?.cancel()
            daemonBackfillJob = null
            stayedOnlineSinceSync = false
            preparedKey = null
            hostCache.clearPrepared()
            browserTabsTracker.resetForConnectionChange()
            _state.update {
                it.copy(
                    prepared = null,
                    browserTabsBySession = emptyMap(),
                    sessionViewers = emptyMap(),
                )
            }
            updateTrackerState { it.connectionChanged(connected = false, nowMs = nowMs()) }
            app?.onHostDisconnectedForPairing(id)
            if (st is ConnectionState.Offline || st is ConnectionState.Failed) {
                app?.onHostNeedsOfflineAutoHeal(this)
            }
        }
        runCatching { app?.syncWidgetsAndLiveNotifications() }
    }

    private fun observeRemote(ch: RemoteChannel) {
        // 统一消费非合流的 ChannelMessage 流（1:1 对齐 iOS HostModel.handle）：
        // 避免 StateFlow 合流吞掉静默断线未恢复重连时的 Reconnecting -> Online 过渡导致永远不刷新
        // Undispatched, so that it listens before this returns: a message nobody hears is lost, and the
        // computer would show as connecting until the connection dropped.
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            ch.messages.collect { msg ->
                handleChannelMessage(msg)
            }
        }
        // 先对齐订阅前的当前连接态（例如刚配对完接管的已在线通道，其首个 State(Online) 已在订阅前发出）
        val initialState = ch.connectionState.value
        applyConnectionState(initialState, shouldRefreshIfOnline = initialState is ConnectionState.Online)

        scope.launch {
            ch.hostState.collect { h ->
                val main = currentRelayMain()
                val snapshot = currentRegionSnapshot()
                val ownEndpoints = h.relay?.ownEndpoints(main) { isOfficialOrigin(it, main, snapshot) } ?: emptyList()
                val ownEndpoint = ownEndpoints.firstOrNull()
                val ownOrigin = ownEndpoint?.url
                val usesOfficial = usesOfficialRelay(h.relay, main, snapshot)
                _state.update { cur ->
                    val updated = cur.copy(
                        name = h.effectiveName,
                        platform = h.platform ?: cur.platform,
                        version = h.version ?: cur.version,
                        deviceName = h.deviceName ?: cur.deviceName,
                        accountId = h.accountId,
                        ownRelay = ownOrigin,
                        ownRelayName = ownOrigin?.let { OwnRelay.name(it) },
                        ownRelayPinned = !ownEndpoint?.pin.isNullOrBlank(),
                        ownRelays = ownEndpoints,
                        relayGroups = h.relay?.groups,
                        relayPolicy = h.relay?.policy,
                        usesKettuRelay = usesOfficial,
                        officialRelayActive = computeOfficialRelayActive(usesOfficial),
                        relayRoutePreference = h.relayRoutePreference,
                        directAddresses = h.addresses,
                    )
                    updated.copy(reachLabel = updated.displayReachLabel(snapshot, main))
                }
                app?.syncOwnRelays()
            }
        }
        scope.launch {
            ch.reachState.collect { reach ->
                _state.update { cur ->
                    val nextProblem = when (reach) {
                        is HostReach.Direct, is HostReach.Relay -> null
                        is HostReach.Missed -> reach.relay
                        null -> cur.missedProblem
                    }
                    val updated = cur.copy(
                        reach = reach,
                        missedProblem = nextProblem,
                    )
                    updated.copy(reachLabel = updated.displayReachLabel(currentRegionSnapshot(), currentRelayMain()))
                }
            }
        }
        scope.launch {
            ch.welcomeState.collect { welcome ->
                if (welcome != null) {
                    daemonBackfillLimitHit = false
                    daemonBackfillAttempts = 0
                    maybeBackfillDaemonAccount()
                }
            }
        }
    }

    /** 存量已配对但尚未登录账号的 daemon 在线后，后台静默以 existing 模式补登入账（超额不断连、不踢人）。 */
    fun maybeBackfillDaemonAccount() {
        val ch = remote ?: return
        val currentApp = app ?: return
        if (!isOnline || daemonBackfillLimitHit) return
        val initialWelcome = ch.welcomeState.value ?: return
        if (!currentApp.needsDaemonAccountAttach(initialWelcome)) return
        if (daemonBackfillJob?.isActive == true) return
        daemonBackfillJob = scope.launch {
            daemonBackfillMutex.withLock {
                val backoffsMs = longArrayOf(30_000L, 120_000L, 600_000L, 3_600_000L)
                while (isActive && isOnline && !daemonBackfillLimitHit) {
                    val welcome = ch.welcomeState.value ?: break
                    if (!currentApp.needsDaemonAccountAttach(welcome)) break
                    if (daemonBackfillAttempts > 0) {
                        val waitMs = backoffsMs[(daemonBackfillAttempts - 1).coerceAtMost(backoffsMs.lastIndex)]
                        delay(waitMs)
                        if (!isActive || !isOnline || daemonBackfillLimitHit) break
                    }
                    val latestWelcome = ch.welcomeState.value ?: break
                    if (!currentApp.needsDaemonAccountAttach(latestWelcome)) break
                    when (currentApp.attachDaemonAccount(ch, latestWelcome, DaemonDelegationMode.EXISTING)) {
                        is AppModel.DaemonAttachOutcome.Attached,
                        is AppModel.DaemonAttachOutcome.NotNeeded,
                        is AppModel.DaemonAttachOutcome.OtherAccount,
                        -> {
                            daemonBackfillAttempts = 0
                            break
                        }
                        is AppModel.DaemonAttachOutcome.DeviceLimit -> {
                            // 存量主机超额时仅停止本连接周期重试，不踢人、不断连
                            daemonBackfillLimitHit = true
                            break
                        }
                        is AppModel.DaemonAttachOutcome.Failed -> {
                            daemonBackfillAttempts += 1
                        }
                    }
                }
            }
        }
    }

    /** 处理来自 RemoteChannel 的单条非合流通道消息（状态切换、会话恢复、重同步与关闭）。 */
    internal fun handleChannelMessage(msg: ChannelMessage) {
        when (msg) {
            is ChannelMessage.Resumed -> {
                resuming = true
            }
            is ChannelMessage.State -> {
                val shouldRefresh = msg.state is ConnectionState.Online && !resuming
                if (msg.state is ConnectionState.Online) {
                    resuming = false
                }
                applyConnectionState(msg.state, shouldRefreshIfOnline = shouldRefresh)
            }
            is ChannelMessage.Features -> {
                if (SESSION_LIST_DELTA_FEATURE !in msg.features) {
                    sessionsRevision = null
                }
            }
            is ChannelMessage.Terminal -> _state.update { it.copy(terminalAllowed = msg.allowed) }
            is ChannelMessage.TerminalsRestarted -> {
                _terminalsRestarted.tryEmit(msg.ids)
            }
            is ChannelMessage.Waiting -> _state.update {
                it.copy(retryAttempt = msg.attempt, retryUntilMs = msg.untilEpochMs)
            }
            is ChannelMessage.Closing -> {
                _state.update { cur ->
                    val updated = cur.copy(closingReason = msg.reason)
                    updated.copy(reachLabel = updated.displayReachLabel(currentRegionSnapshot(), currentRelayMain()))
                }
                if (msg.reason.forgetsDevice) {
                    val modelReason = sh.kettu.kit.model.ClosingReason.fromRaw(msg.reason.rawValue)
                        ?: sh.kettu.kit.model.ClosingReason.REMOVED
                    hostCache.closed(modelReason)
                    browserTabsTracker.resetForConnectionChange()
                    refreshResetGeneration.incrementAndGet()
                    sessionsSyncEpoch.incrementAndGet()
                    sessionsNeedsBaselineSync = true
                    resumedCatchUpJob?.cancel()
                    resumedCatchUpJob = null
                    pendingBotReplyCatchUp = true
                    app?.onHostForgottenForCatchUp(id)
                    clearActiveEventBuffer()
                    resetSessionSummaryMutationTracking()
                    cancelConflictRetryJob()
                    sessionsRevision = null
                    hasLiveLists = false
                    hasLiveTasks = false
                    hasLiveAgents = false
                    lastListsSyncAtMs = 0L
                    lastLiveSignalAtMs = 0L
                    stayedOnlineSinceSync = false
                    shownSessionIds.clear()
                    lastReportedShownIds = null
                    disposeAllSessionModels()
                    sessionOutputsCache.clear()
                    synchronized(sessionReadAnchors) { sessionReadAnchors.clear() }
                    _state.update {
                        it.copy(
                            browserTabsBySession = emptyMap(),
                            sessionViewers = emptyMap(),
                            sshServers = emptyList(),
                        )
                    }
                    publishCache()
                    clearAllBotAvatars()
                    deviceCache?.remove(id)
                    clearPendingDeleteDrafts()
                    stopSavingDrafts()
                    drafts?.remove(id)
                    (fileEditorDraftsOverride ?: app?.fileEditorDrafts)?.removeHost(id)
                    runCatching { app?.syncWidgetsAndLiveNotifications() }
                }
            }
            is ChannelMessage.Resync -> {
                stayedOnlineSinceSync = false
                sessionsNeedsBaselineSync = true
                resumedCatchUpJob?.cancel()
                resumedCatchUpJob = null
                pendingBotReplyCatchUp = true
                sessionsSyncEpoch.incrementAndGet()
                sessionOutputsCache.invalidateStamps()
                _state.update { it.copy(resyncEpoch = it.resyncEpoch + 1L) }
                scheduleRefresh()
                sessionModels.values.toList().forEach { model ->
                    runCatching { model.resync() }
                }
            }
            else -> Unit
        }
    }

    private fun observeHostEvents() {
        scope.launch {
            channel.events.collect { raw ->
                // 单条事件解析失败必须安全忽略，绝不能让异常杀死整个主机的实时事件订阅协程
                val parsed = HostEventMessage.fromJsonOrNull(raw.payload, raw.name) ?: return@collect
                val affectedDomains: List<ListDomain> = when (parsed) {
                    is HostEventMessage.SessionSummaryUpdated,
                    is HostEventMessage.SessionRemoved,
                    -> listOf(ListDomain.SESSIONS)
                    is HostEventMessage.AgentStatusUpdated -> listOf(ListDomain.AGENTS)
                    is HostEventMessage.AgentRemoved -> listOf(ListDomain.AGENTS, ListDomain.OPTIONS)
                    is HostEventMessage.AgentOptionsUpdated -> listOf(ListDomain.OPTIONS)
                    is HostEventMessage.ProjectsChanged -> listOf(ListDomain.PROJECTS)
                    is HostEventMessage.TaskChanged,
                    is HostEventMessage.TaskRemoved,
                    -> listOf(ListDomain.TASKS)
                    is HostEventMessage.BotChanged,
                    is HostEventMessage.BotRemoved,
                    is HostEventMessage.BotRequestUpdated,
                    is HostEventMessage.BotChannelsChanged,
                    is HostEventMessage.BotGroupsChanged,
                    -> listOf(ListDomain.BOTS)
                    is HostEventMessage.BotMemoryProposals,
                    is HostEventMessage.BotTargetsChanged,
                    is HostEventMessage.BotHostOnline,
                    is HostEventMessage.SshVaultChanged,
                    is HostEventMessage.SshLeases,
                    is HostEventMessage.SessionPatches,
                    is HostEventMessage.BrowserTabs,
                    is HostEventMessage.McpCheckChanged,
                    is HostEventMessage.McpToolsChanged,
                    is HostEventMessage.MarketConnectionChanged,
                    is HostEventMessage.ProvidersChanged,
                    is HostEventMessage.AgentProvidersChanged,
                    is HostEventMessage.AgentInboxChanged,
                    is HostEventMessage.Other,
                    -> emptyList()
                }
                val affectsLists = affectedDomains.isNotEmpty() || parsed is HostEventMessage.BotMemoryProposals
                if (parsed is HostEventMessage.ProvidersChanged) {
                    synchronized(listRevisionLock) { providersRevision += 1L }
                    scope.launch { refreshProviders() }
                }
                if (parsed is HostEventMessage.AgentProvidersChanged) {
                    synchronized(listRevisionLock) { agentProvidersRevision += 1L }
                    scope.launch { refreshAgentProviders() }
                }
                if (parsed is HostEventMessage.BrowserTabs) {
                    browserTabsTracker.applyEvent(parsed.sessionId, parsed.tabs)
                    _state.update { it.copy(browserTabsBySession = browserTabsTracker.snapshot()) }
                }
                if (parsed is HostEventMessage.SshVaultChanged) {
                    _state.update { it.copy(sshServers = parsed.snapshot.activeServers) }
                }
                if (parsed is HostEventMessage.SshLeases) {
                    _state.update { it.copy(sshLeases = parsed.leases) }
                }
                if (parsed is HostEventMessage.BotTargetsChanged || parsed is HostEventMessage.BotHostOnline) {
                    scope.launch { refreshBotTargets() }
                }
                if (parsed is HostEventMessage.MarketConnectionChanged) {
                    marketplaceState.applyConnectionChange(
                        serverId = parsed.change.serverId,
                        connection = parsed.change.connection,
                    )
                }
                if (parsed is HostEventMessage.McpCheckChanged || parsed is HostEventMessage.McpToolsChanged) {
                    marketplaceState.markInstalledDirty()
                }
                if (parsed is HostEventMessage.AgentInboxChanged) {
                    app?.agentInbox?.receive(id, parsed.payload)
                }
                if (affectsLists) {
                    if (isOnline) {
                        lastLiveSignalAtMs = nowMs()
                    }
                    val effectiveEvent = if (
                        parsed is HostEventMessage.BotChanged &&
                        isOnline &&
                        parsed.bot.unread &&
                        botScreens.isShowing(parsed.bot.id)
                    ) {
                        HostEventMessage.BotChanged(parsed.bot.copy(unread = false))
                    } else {
                        parsed
                    }
                    if (affectedDomains.isNotEmpty()) {
                        synchronized(listRevisionLock) {
                            when (parsed) {
                                is HostEventMessage.SessionSummaryUpdated -> {
                                    sessionSummaryChangeSeq += 1L
                                    sessionSummaryMutationSeqById[parsed.summary.id] = sessionSummaryChangeSeq
                                }
                                is HostEventMessage.SessionRemoved -> {
                                    sessionSummaryChangeSeq += 1L
                                    sessionSummaryMutationSeqById[parsed.sessionId] = sessionSummaryChangeSeq
                                }
                                else -> Unit
                            }
                            for (domain in affectedDomains) {
                                domainEventRevisions[domain.ordinal] += 1L
                                val buffer = activeEventBuffer
                                if (buffer != null && domain in buffer.trackedDomains) {
                                    buffer.eventsByDomain.getOrPut(domain) { mutableListOf() }.add(effectiveEvent)
                                }
                            }
                        }
                    }
                    val preparedBefore = hostCache.prepared?.id
                    invalidateBotAvatarForEvent(effectiveEvent)
                    hostCache.apply(effectiveEvent)
                    if (preparedBefore != null && hostCache.prepared == null) {
                        preparedKey = null
                    }
                    publishCache()
                    persistLists()
                }
                if (parsed is HostEventMessage.TaskChanged) {
                    app?.requests?.onTaskChanged(id, parsed.task)
                    app?.taskScreenState?.syncTaskSummary(TaskRef(id, parsed.task.id), parsed.task)
                    app?.stoppedWorkflowBanners?.onTaskChanged(id, parsed.task)
                }
                if (parsed is HostEventMessage.TaskRemoved) {
                    app?.requests?.evictTask(id, parsed.taskId)
                    app?.taskScreenState?.removeTask(TaskRef(id, parsed.taskId))
                    app?.stoppedWorkflowBanners?.onTaskRemoved(id, parsed.taskId)
                    taskSessionsLoadedKeys.remove(parsed.taskId)
                }
                if (parsed is HostEventMessage.SessionSummaryUpdated) {
                    val updatedSummary = parsed.summary
                    if (updatedSummary.origin == SessionOrigin.TASK ||
                        updatedSummary.id in _state.value.taskSessionsById
                    ) {
                        _state.update { cur ->
                            cur.copy(taskSessionsById = cur.taskSessionsById + (updatedSummary.id to updatedSummary))
                        }
                    }
                    val eventRev = parsed.rev
                    val currentRev = sessionsRevision
                    // Only advance sessionsRevision from live events once baseline sync is caught up;
                    // advancing it before reconnect/Resync catch-up would skip missed transitions for other sessions.
                    if (eventRev != null && currentRev != null && !sessionsNeedsBaselineSync) {
                        sessionsRevision = maxOf(currentRev, eventRev)
                    }
                    app?.notifications?.sessionChanged(id, parsed.summary)
                    app?.requests?.onSessionSummary(this@HostModel, parsed.summary)
                    if (!sessionsNeedsBaselineSync && !pendingBotReplyCatchUp) {
                        onLiveSessionSummary?.invoke(this@HostModel, parsed.summary)
                            ?: app?.onLiveSessionSummary(this@HostModel, parsed.summary)
                    }
                }
                if (parsed is HostEventMessage.SessionRemoved) {
                    val eventRev = parsed.rev
                    val currentRev = sessionsRevision
                    if (eventRev != null && currentRev != null && !sessionsNeedsBaselineSync) {
                        sessionsRevision = maxOf(currentRev, eventRev)
                    }
                    sessionWatches.onSessionRemoved(parsed.sessionId)
                    removeSessionModel(parsed.sessionId)
                    sessionOutputsCache.remove(parsed.sessionId)
                    clearSessionAnchor(parsed.sessionId)
                    browserTabsTracker.removeSession(parsed.sessionId)
                    _state.update { cur ->
                        cur.copy(
                            browserTabsBySession = browserTabsTracker.snapshot(),
                            sessionViewers = cur.sessionViewers - parsed.sessionId,
                            taskSessionsById = cur.taskSessionsById - parsed.sessionId,
                        )
                    }
                    if (shownSessionIds.remove(parsed.sessionId)) {
                        syncShownSessions()
                    }
                    saveDraft(parsed.sessionId, SessionDraft())
                    app?.notifications?.cancelForSession(id, parsed.sessionId)
                }
                sessionModels.values.toList().forEach { model ->
                    runCatching { model.handleHostEvent(parsed) }
                }
                if (parsed is HostEventMessage.Other) {
                    if (parsed.type == "devices.restarted") {
                        deviceListWatcher.onDevicesRestarted()
                    }
                    val hostLoad = HostLoad.fromEvent(parsed.json)
                    if (hostLoad != null) {
                        recordLoad(hostLoad)
                    }
                    HostAttention.fromEvent(parsed.json)?.let { app?.onAttention(this@HostModel, it) }
                    val adminEvent = (parsed.json as? JsonObject)?.let { HostAdminEvent.fromJson(it) }
                    when (adminEvent) {
                        is HostAdminEvent.UpdatesChanged -> applyUpdateStatus(adminEvent.status)
                        is HostAdminEvent.SettingsChanged -> applyHostSettings(adminEvent.settings)
                        is HostAdminEvent.DiagnosticsChanged -> applyDiagnosticsStatus(adminEvent.status)
                        is HostAdminEvent.ThemesChanged -> app?.onHostThemesChanged(this@HostModel, adminEvent.themes)
                        is HostAdminEvent.Discovery,
                        is HostAdminEvent.DeviceJoined,
                        -> app?.onHostAdminPairingEvent(this@HostModel, adminEvent)
                        else -> Unit
                    }
                    val otherEventName = (parsed.json as? JsonObject)
                        ?.get("event")
                        ?.let { (it as? kotlinx.serialization.json.JsonPrimitive)?.content }
                    if (otherEventName == "plugins.changed") {
                        marketplaceState.markInstalledDirty()
                        scope.launch { refreshPluginRefs() }
                        scope.launch { refreshKettuCommands() }
                    }
                    SessionViewer.fromEvent(parsed.json)?.let { (sid, viewers) ->
                        _state.update { cur ->
                            val next = if (viewers.isEmpty()) cur.sessionViewers - sid else cur.sessionViewers + (sid to viewers)
                            cur.copy(sessionViewers = next)
                        }
                    }
                }
                if (affectsLists) {
                    runCatching { app?.syncWidgetsAndLiveNotifications() }
                }
            }
        }
    }

    private fun persistLists() {
        // 仅当内存缓存已建立完整列表且处于在线或实时数据态时写盘，避免覆盖已有完整离线快照
        if (hostCache.loaded && (hasLiveLists || isOnline || remote == null)) {
            deviceCache?.save(hostCache.cached(), id)
        }
    }

    private fun recordLoad(next: HostLoad) {
        _state.update { cur ->
            val updatedLive = cur.liveLoad?.receive(next) ?: LiveLoad.create(next)
            cur.copy(load = next, liveLoad = updatedLive)
        }
    }

    private fun clearActiveEventBuffer() {
        synchronized(listRevisionLock) {
            activeEventBuffer = null
        }
    }

    private fun resetSessionSummaryMutationTracking() {
        synchronized(listRevisionLock) {
            sessionSummaryChangeSeq += 1L
            sessionsBaselineChangeSeq = sessionSummaryChangeSeq
            sessionSummaryMutationSeqById.clear()
        }
    }

    internal fun sessionSummaryVersion(sessionId: String): Long = synchronized(listRevisionLock) {
        maxOf(sessionsBaselineChangeSeq, sessionSummaryMutationSeqById[sessionId] ?: 0L)
    }

    /**
     * Reconciles a cached [SessionSummary] against a freshly fetched live [SessionView]
     * (such as a terminal `closed` stored snapshot from `sessions.open`) when no newer
     * session summary/removal event or baseline sync touched that session while loading.
     */
    internal fun reconcileSessionSummaryFromSnapshot(
        view: SessionView,
        expectedSummaryVersion: Long,
    ) {
        if (!isOnline) return
        val cached = synchronized(listRevisionLock) {
            val currentVersion = maxOf(
                sessionsBaselineChangeSeq,
                sessionSummaryMutationSeqById[view.id] ?: 0L,
            )
            if (currentVersion != expectedSummaryVersion) return
            hostCache.summaries[view.id] ?: return
        }
        if (cached.prepared != null) return
        if (view.updatedAt > 0.0 && view.updatedAt < cached.updatedAt) return
        val nextTurnStartedAt = if (view.isActivelyRunning) view.turnStartedAt else null
        val nextPlan = if (view.status == SessionStatus.CLOSED) null else cached.plan
        val nextUpdatedAt = maxOf(cached.updatedAt, view.updatedAt)
        val reconciled = cached.copy(
            status = view.status,
            turnStartedAt = nextTurnStartedAt,
            updatedAt = nextUpdatedAt,
            plan = nextPlan,
            interrupted = view.interrupted,
        )
        if (reconciled == cached) return
        hostCache.apply(HostEventMessage.SessionSummaryUpdated(reconciled))
        publishCache()
        persistLists()
        app?.notifications?.sessionChanged(id, reconciled)
        runCatching { app?.syncWidgetsAndLiveNotifications() }
    }

    private fun cancelConflictRetryJob() {
        val job = synchronized(conflictRetryLock) {
            val previous = conflictRetryJob
            conflictRetryJob = null
            previous
        }
        job?.cancel()
    }

    private fun hasActiveConflictRetryJob(): Boolean = synchronized(conflictRetryLock) {
        conflictRetryJob?.isActive == true
    }

    private fun resumePendingConflictRetryIfNeeded() {
        scope.launch {
            refreshMutex.withLock {
                val currentGen = refreshResetGeneration.get()
                if (pendingConflictResetGen != currentGen) {
                    pendingConflictDomains.clear()
                    pendingConflictResetGen = currentGen
                    conflictRetryAttempt = 0
                    refreshCycleHasSuccess = false
                    return@withLock
                }
                if (!isOnline || pendingConflictDomains.isEmpty() || hasActiveConflictRetryJob()) {
                    return@withLock
                }
                conflictRetryAttempt = 0
                scheduleConflictRetryLocked(currentGen)
            }
        }
    }

    private fun scheduleConflictRetryLocked(resetGen: Long) {
        if (!isOnline || pendingConflictDomains.isEmpty()) return
        if (refreshResetGeneration.get() != resetGen) return
        val attemptIndex = conflictRetryAttempt
        val delayMs = CONFLICT_RETRY_BACKOFF_MS[attemptIndex.coerceAtMost(CONFLICT_RETRY_BACKOFF_MS.lastIndex)]
        val allowFallbackMerge = attemptIndex >= CONFLICT_RETRY_BACKOFF_MS.lastIndex
        conflictRetryAttempt = attemptIndex + 1
        lateinit var scheduledJob: Job
        scheduledJob = scope.launch(start = CoroutineStart.LAZY) {
            delay(delayMs)
            runConflictRetry(
                scheduledJob = scheduledJob,
                expectedResetGen = resetGen,
                allowFallbackMerge = allowFallbackMerge,
            )
        }
        val previousJob = synchronized(conflictRetryLock) {
            val previous = conflictRetryJob
            conflictRetryJob = scheduledJob
            previous
        }
        previousJob?.cancel()
        scheduledJob.start()
    }

    private suspend fun runConflictRetry(
        scheduledJob: Job,
        expectedResetGen: Long,
        allowFallbackMerge: Boolean,
    ) {
        refreshMutex.withLock {
            val isCurrent = synchronized(conflictRetryLock) {
                if (conflictRetryJob === scheduledJob) {
                    conflictRetryJob = null
                    true
                } else {
                    false
                }
            }
            if (!isCurrent) return
            if (refreshResetGeneration.get() != expectedResetGen) {
                pendingConflictDomains.clear()
                pendingConflictResetGen = refreshResetGeneration.get()
                conflictRetryAttempt = 0
                refreshCycleHasSuccess = false
                return
            }
            if (!isOnline) return
            if (pendingConflictDomains.isEmpty()) return
            val domains = EnumSet.copyOf(pendingConflictDomains)
            refreshDomainsLocked(
                domains = domains,
                includeProviders = false,
                allowImmediateRetry = false,
                allowFallbackMerge = allowFallbackMerge,
                resetGen = expectedResetGen,
            )
        }
    }

    /** Fetches all host base lists with partial-failure tolerance and per-domain live-event conflict protection. */
    suspend fun refreshAll() {
        refreshMutex.withLock {
            cancelConflictRetryJob()
            val resetGen = refreshResetGeneration.get()
            pendingConflictDomains.clear()
            pendingConflictResetGen = resetGen
            conflictRetryAttempt = 0
            refreshCycleHasSuccess = false
            refreshDomainsLocked(
                domains = EnumSet.allOf(ListDomain::class.java),
                includeProviders = true,
                allowImmediateRetry = true,
                allowFallbackMerge = false,
                resetGen = resetGen,
            )
        }
    }

    private suspend fun refreshDomainsLocked(
        domains: Set<ListDomain>,
        includeProviders: Boolean,
        allowImmediateRetry: Boolean,
        allowFallbackMerge: Boolean,
        resetGen: Long,
    ) {
        val startRevisions = LongArray(ListDomain.entries.size)
        var startProvidersRev = 0L
        var startAgentProvidersRev = 0L
        val startSessionsSyncEpoch = sessionsSyncEpoch.get()
        // Always buffer concurrent session events so high-frequency session.summary updates from active
        // sessions merge cleanly over the baseline snapshot on round 1 instead of discarding sessions.list.
        val bufferedDomains: Set<ListDomain> = when {
            allowFallbackMerge -> domains
            ListDomain.SESSIONS in domains -> EnumSet.of(ListDomain.SESSIONS)
            else -> emptySet()
        }
        val eventBuffer = if (bufferedDomains.isNotEmpty()) ConcurrentEventBuffer(bufferedDomains) else null
        synchronized(listRevisionLock) {
            for (domain in domains) {
                startRevisions[domain.ordinal] = domainEventRevisions[domain.ordinal]
            }
            startProvidersRev = providersRevision
            startAgentProvidersRev = agentProvidersRevision
            if (eventBuffer != null) {
                activeEventBuffer = eventBuffer
            }
        }

        val supportsDelta = ListDomain.SESSIONS in domains && channel.hasFeature(SESSION_LIST_DELTA_FEATURE)
        val requestSince = if (supportsDelta) (sessionsRevision ?: 0L) else null
        val endRevisions = LongArray(ListDomain.entries.size)
        var endProvidersRev = 0L
        var endAgentProvidersRev = 0L
        var recordedEvents: Map<ListDomain, List<HostEventMessage>> = emptyMap()
        val fetched = try {
            coroutineScope {
                val sessionsDeferred = if (ListDomain.SESSIONS in domains) {
                    async {
                        runCatching {
                            if (requestSince != null) {
                                SessionsFetchResult.Delta(client.sessionsDelta(since = requestSince))
                            } else {
                                SessionsFetchResult.Legacy(client.sessionsAndRunState())
                            }
                        }
                    }
                } else {
                    null
                }
                val projectsDeferred = if (ListDomain.PROJECTS in domains) {
                    async { runCatching { client.projects() } }
                } else {
                    null
                }
                val noProjectDeferred = if (ListDomain.PROJECTS in domains) {
                    async { runCatching { client.rpcNoProject() } }
                } else {
                    null
                }
                val agentsDeferred = if (ListDomain.AGENTS in domains) {
                    async { runCatching { client.agents() } }
                } else {
                    null
                }
                val optionsDeferred = if (ListDomain.OPTIONS in domains) {
                    async { runCatching { client.agentOptions() } }
                } else {
                    null
                }
                val tasksDeferred = if (ListDomain.TASKS in domains) {
                    async { runCatching { client.tasks() } }
                } else {
                    null
                }
                val botsDeferred = if (ListDomain.BOTS in domains) {
                    async { runCatching { client.bots() } }
                } else {
                    null
                }
                val botGroupsDeferred = if (ListDomain.BOTS in domains) {
                    async { runCatching { client.rpcBotGroups() } }
                } else {
                    null
                }
                val providersDeferred = if (includeProviders) {
                    async { runCatching { client.listProviders() } }
                } else {
                    null
                }
                val agentProvidersDeferred = if (includeProviders) {
                    async { runCatching { client.listAllAgentProviders() } }
                } else {
                    null
                }
                FetchedLists(
                    sessions = sessionsDeferred?.await(),
                    projects = projectsDeferred?.await(),
                    noProject = noProjectDeferred?.await(),
                    agents = agentsDeferred?.await(),
                    options = optionsDeferred?.await(),
                    tasks = tasksDeferred?.await(),
                    bots = botsDeferred?.await(),
                    botGroups = botGroupsDeferred?.await(),
                    providers = providersDeferred?.await(),
                    agentProviders = agentProvidersDeferred?.await(),
                )
            }.also {
                synchronized(listRevisionLock) {
                    for (domain in domains) {
                        endRevisions[domain.ordinal] = domainEventRevisions[domain.ordinal]
                    }
                    endProvidersRev = providersRevision
                    endAgentProvidersRev = agentProvidersRevision
                    recordedEvents = if (eventBuffer != null && activeEventBuffer === eventBuffer) {
                        activeEventBuffer = null
                        eventBuffer.eventsByDomain.mapValues { it.value.toList() }
                    } else {
                        emptyMap()
                    }
                }
            }
        } finally {
            if (eventBuffer != null) {
                synchronized(listRevisionLock) {
                    if (activeEventBuffer === eventBuffer) {
                        activeEventBuffer = null
                    }
                }
            }
        }

        if (refreshResetGeneration.get() != resetGen) {
            pendingConflictDomains.clear()
            pendingConflictResetGen = refreshResetGeneration.get()
            conflictRetryAttempt = 0
            refreshCycleHasSuccess = false
            return
        }
        if (!isOnline) {
            pendingConflictDomains.addAll(domains)
            pendingConflictResetGen = resetGen
            return
        }

        // Apply SESSIONS immediately via baseline + buffered event replay, and apply non-conflicting
        // domains right away; only conflicted non-session domains retry with bounded backoff.
        val conflictedDomains = EnumSet.noneOf(ListDomain::class.java)
        val domainsToApply = EnumSet.noneOf(ListDomain::class.java)
        for (domain in domains) {
            val changed = endRevisions[domain.ordinal] != startRevisions[domain.ordinal]
            val mergeable = allowFallbackMerge || domain == ListDomain.SESSIONS
            if (changed && !mergeable) {
                conflictedDomains.add(domain)
            } else {
                domainsToApply.add(domain)
            }
        }

        var anyCoreApplied = false
        var anyDataApplied = false
        var sessionsApplied = false
        var tasksApplied = false
        val failedRetryDomains = EnumSet.noneOf(ListDomain::class.java)
        var anyCoreFailed = false

        if (ListDomain.SESSIONS in domainsToApply) {
            val sessionsResult = fetched.sessions
            if (sessionsResult != null && sessionsResult.isSuccess) {
                val concurrentSessionEvents = if (
                    endRevisions[ListDomain.SESSIONS.ordinal] != startRevisions[ListDomain.SESSIONS.ordinal]
                ) {
                    recordedEvents[ListDomain.SESSIONS].orEmpty()
                } else {
                    emptyList()
                }
                applyFetchedSessions(
                    result = sessionsResult.getOrThrow(),
                    concurrentEvents = concurrentSessionEvents,
                    syncEpochUnchanged = sessionsSyncEpoch.get() == startSessionsSyncEpoch,
                )
                sessionsApplied = true
                anyCoreApplied = true
                anyDataApplied = true
            } else if (sessionsResult != null && sessionsResult.isFailure) {
                anyCoreFailed = true
                if (!allowFallbackMerge) {
                    failedRetryDomains.add(ListDomain.SESSIONS)
                }
            }
        }
        if (ListDomain.PROJECTS in domainsToApply) {
            val projectEvents = if (
                endRevisions[ListDomain.PROJECTS.ordinal] != startRevisions[ListDomain.PROJECTS.ordinal]
            ) {
                recordedEvents[ListDomain.PROJECTS].orEmpty()
            } else {
                emptyList()
            }
            var projectsUpdated = false
            fetched.projects?.onSuccess {
                hostCache.loadProjects(it)
                projectsUpdated = true
                anyCoreApplied = true
                anyDataApplied = true
            }?.onFailure {
                anyCoreFailed = true
                if (!allowFallbackMerge) {
                    failedRetryDomains.add(ListDomain.PROJECTS)
                }
            }
            fetched.noProject?.onSuccess {
                hostCache.loadNoProject(it)
                projectsUpdated = true
                anyDataApplied = true
            }
            if (projectsUpdated && projectEvents.isNotEmpty()) {
                for (event in projectEvents) {
                    hostCache.apply(event)
                }
            }
        }
        if (ListDomain.AGENTS in domainsToApply) {
            fetched.agents?.onSuccess {
                hasLiveAgents = true
                hostCache.loadAgents(it)
                if (endRevisions[ListDomain.AGENTS.ordinal] != startRevisions[ListDomain.AGENTS.ordinal]) {
                    for (event in recordedEvents[ListDomain.AGENTS].orEmpty()) {
                        hostCache.apply(event)
                    }
                }
                anyCoreApplied = true
                anyDataApplied = true
            }
        }
        if (ListDomain.OPTIONS in domainsToApply) {
            fetched.options?.onSuccess {
                hostCache.loadAgentOptions(it)
                if (endRevisions[ListDomain.OPTIONS.ordinal] != startRevisions[ListDomain.OPTIONS.ordinal]) {
                    for (event in recordedEvents[ListDomain.OPTIONS].orEmpty()) {
                        hostCache.apply(event)
                    }
                }
                anyCoreApplied = true
                anyDataApplied = true
            }
        }
        if (ListDomain.TASKS in domainsToApply) {
            fetched.tasks?.onSuccess {
                hasLiveTasks = true
                hostCache.loadTasks(it)
                if (endRevisions[ListDomain.TASKS.ordinal] != startRevisions[ListDomain.TASKS.ordinal]) {
                    for (event in recordedEvents[ListDomain.TASKS].orEmpty()) {
                        hostCache.apply(event)
                    }
                }
                tasksApplied = true
                anyCoreApplied = true
                anyDataApplied = true
            }
        }
        if (ListDomain.BOTS in domainsToApply) {
            var botsUpdated = false
            fetched.bots?.onSuccess {
                invalidateChangedBotAvatars(it)
                hostCache.loadBots(it)
                botsUpdated = true
                anyCoreApplied = true
                anyDataApplied = true
            }
            fetched.botGroups?.onSuccess {
                hostCache.loadBotGroups(it)
                botsUpdated = true
                anyDataApplied = true
            }
            if (botsUpdated) {
                if (endRevisions[ListDomain.BOTS.ordinal] != startRevisions[ListDomain.BOTS.ordinal]) {
                    for (event in recordedEvents[ListDomain.BOTS].orEmpty()) {
                        invalidateBotAvatarForEvent(event)
                        hostCache.apply(event)
                    }
                }
                if (isOnline) {
                    for (botId in botScreens.shownBotIds) {
                        hostCache.clearBotUnread(botId)
                    }
                }
            }
        }

        if (includeProviders) {
            val loadedProviders = fetched.providers?.getOrNull()?.takeIf { endProvidersRev == startProvidersRev }
            val loadedAgentProviders =
                fetched.agentProviders?.getOrNull()?.takeIf { endAgentProvidersRev == startAgentProvidersRev }
            if (loadedProviders != null || loadedAgentProviders != null) {
                _state.update { cur ->
                    cur.copy(
                        providers = loadedProviders ?: cur.providers,
                        agentProviders = loadedAgentProviders ?: cur.agentProviders,
                    )
                }
            }
        }

        if (anyCoreApplied) {
            refreshCycleHasSuccess = true
        }
        val retryDomains = EnumSet.copyOf(conflictedDomains).apply {
            addAll(failedRetryDomains)
        }
        pendingConflictDomains.removeAll(domainsToApply)
        pendingConflictDomains.addAll(retryDomains)
        pendingConflictResetGen = resetGen

        val cycleSettled = retryDomains.isEmpty() && pendingConflictDomains.isEmpty()
        val canFinalizeLiveSync = cycleSettled &&
            !anyCoreFailed &&
            (anyCoreApplied || (refreshCycleHasSuccess && isOnline))

        if (anyDataApplied || canFinalizeLiveSync) {
            val syncedAt = nowMs()
            lastLiveSignalAtMs = maxOf(lastLiveSignalAtMs, syncedAt)
            if (canFinalizeLiveSync) {
                hasLiveLists = true
                lastListsSyncAtMs = syncedAt
                stayedOnlineSinceSync = isOnline
                refreshCycleHasSuccess = false
                conflictRetryAttempt = 0
            }
            publishCache()
            if (tasksApplied) {
                val liveTasks = hostCache.tasks
                app?.requests?.reconcileHostTasks(id, liveTasks)
                app?.taskScreenState?.reconcileHostTasks(id, liveTasks)
                app?.stoppedWorkflowBanners?.reconcileHostTasks(id, liveTasks)
            }
            if (tasksApplied || sessionsApplied) {
                sessionModels.values.toList().forEach { model ->
                    runCatching { model.onHostTasksSynced() }
                }
            }
            persistLists()
            if (canFinalizeLiveSync) {
                app?.agentInbox?.scheduleLoad(this)
                if (isOnline && pendingBotReplyCatchUp && !sessionsNeedsBaselineSync) {
                    pendingBotReplyCatchUp = false
                    onBotRepliesBaselineSynced?.invoke(this) ?: app?.onHostBotRepliesSynced(this)
                }
            }
            runCatching { app?.syncWidgetsAndLiveNotifications() }
            if (canFinalizeLiveSync) return
        }

        if (retryDomains.isNotEmpty()) {
            if (allowImmediateRetry) {
                refreshDomainsLocked(
                    domains = retryDomains,
                    includeProviders = false,
                    allowImmediateRetry = false,
                    allowFallbackMerge = false,
                    resetGen = resetGen,
                )
            } else {
                if (!anyDataApplied) {
                    persistLists()
                }
                scheduleConflictRetryLocked(resetGen)
            }
            return
        }

        if (pendingConflictDomains.isNotEmpty()) {
            scheduleConflictRetryLocked(resetGen)
            return
        }

        conflictRetryAttempt = 0
        refreshCycleHasSuccess = false
    }

    private fun applyFetchedSessions(
        result: SessionsFetchResult,
        concurrentEvents: List<HostEventMessage>,
        syncEpochUnchanged: Boolean,
    ) {
        val keepPrepared = stayedOnlineSinceSync && isOnline
        val preparedBefore = hostCache.prepared?.id
        when (result) {
            is SessionsFetchResult.Delta -> {
                val delta = result.delta
                val removedSet = if (!delta.full && delta.removed.isNotEmpty()) {
                    delta.removed.toHashSet()
                } else {
                    emptySet()
                }
                hostCache.applySessionsDelta(
                    full = delta.full,
                    changed = delta.changed,
                    removed = delta.removed,
                    clearPreparedOnFull = !keepPrepared,
                )
                if (!delta.full && delta.removed.isNotEmpty()) {
                    var shownChanged = false
                    sessionOutputsCache.removeAll(delta.removed)
                    for (removedId in delta.removed) {
                        removeSessionModel(removedId)
                        if (shownSessionIds.remove(removedId)) shownChanged = true
                        saveDraft(removedId, SessionDraft())
                        app?.notifications?.cancelForSession(id, removedId)
                    }
                    if (shownChanged) syncShownSessions()
                }
                val deltaRev = delta.revision.takeIf { it > 0L }
                val maxReplayedRev = replayConcurrentSessionEvents(
                    concurrentEvents = concurrentEvents,
                    deltaRev = deltaRev,
                    deltaRemovedIds = removedSet,
                )
                if (delta.full) {
                    sessionOutputsCache.retainAll(hostCache.summaries.keys)
                }
                // Reset baseline on full=true (handles host restarts with smaller revisions and legacy rev=0).
                // When a Resync or reconnect arrived mid-fetch, cap at delta.revision (never maxReplayedRev)
                // so the follow-up refresh still fetches any revisions dropped between delta and replay.
                sessionsRevision = if (delta.full) {
                    val baseRev = deltaRev ?: maxReplayedRev.takeIf { it > 0L && syncEpochUnchanged }
                    if (syncEpochUnchanged) {
                        baseRev?.let { maxOf(it, maxReplayedRev) }
                    } else {
                        deltaRev
                    }
                } else {
                    if (syncEpochUnchanged) {
                        maxOf(sessionsRevision ?: 0L, delta.revision, maxReplayedRev)
                    } else {
                        maxOf(sessionsRevision ?: 0L, delta.revision)
                    }
                }
            }
            is SessionsFetchResult.Legacy -> {
                hostCache.loadSessions(result.data.sessions, clearPrepared = !keepPrepared)
                replayConcurrentSessionEvents(
                    concurrentEvents = concurrentEvents,
                    deltaRev = null,
                    deltaRemovedIds = emptySet(),
                )
                sessionOutputsCache.retainAll(hostCache.summaries.keys)
                sessionsRevision = null
            }
        }
        app?.notifications?.sessionsArchived(
            id,
            hostCache.summaries.values.filter { it.archivedAt != null }.map { it.id },
        )
        synchronized(listRevisionLock) {
            sessionSummaryChangeSeq += 1L
            sessionsBaselineChangeSeq = sessionSummaryChangeSeq
        }
        if (syncEpochUnchanged && isOnline) {
            sessionsNeedsBaselineSync = false
        }
        if (preparedBefore != null && hostCache.prepared == null) {
            preparedKey = null
        }
    }

    private fun replayConcurrentSessionEvents(
        concurrentEvents: List<HostEventMessage>,
        deltaRev: Long?,
        deltaRemovedIds: Set<String>,
    ): Long {
        if (concurrentEvents.isEmpty()) return 0L
        var maxReplayedRev = 0L
        for (event in concurrentEvents) {
            when (event) {
                is HostEventMessage.SessionSummaryUpdated -> {
                    val eventRev = event.rev
                    if (event.summary.prepared != null) {
                        hostCache.apply(event)
                    } else if (deltaRev != null && eventRev != null) {
                        if (eventRev > deltaRev) {
                            hostCache.apply(event)
                            maxReplayedRev = maxOf(maxReplayedRev, eventRev)
                        }
                    } else if (event.summary.id !in deltaRemovedIds) {
                        val existing = hostCache.summaries[event.summary.id]
                        if (existing == null || event.summary.updatedAt >= existing.updatedAt) {
                            hostCache.apply(event)
                            if (eventRev != null && eventRev > 0L) {
                                maxReplayedRev = maxOf(maxReplayedRev, eventRev)
                            }
                        }
                    }
                }
                is HostEventMessage.SessionRemoved -> {
                    val eventRev = event.rev
                    if (deltaRev != null && eventRev != null) {
                        if (eventRev > deltaRev) {
                            hostCache.apply(event)
                            maxReplayedRev = maxOf(maxReplayedRev, eventRev)
                        } else if (hostCache.prepared?.id == event.sessionId) {
                            hostCache.apply(event)
                        }
                    } else {
                        hostCache.apply(event)
                        if (eventRev != null && eventRev > 0L) {
                            maxReplayedRev = maxOf(maxReplayedRev, eventRev)
                        }
                    }
                }
                else -> Unit
            }
        }
        return maxReplayedRev
    }

    private sealed class SessionsFetchResult {
        data class Delta(val delta: SessionListDelta) : SessionsFetchResult()
        data class Legacy(val data: sh.kettu.kit.client.SessionsWithRunState) : SessionsFetchResult()
    }

    private data class FetchedLists(
        val sessions: Result<SessionsFetchResult>? = null,
        val projects: Result<List<Project>>? = null,
        val noProject: Result<NoProject>? = null,
        val agents: Result<List<AgentStatus>>? = null,
        val options: Result<List<AgentOptions>>? = null,
        val tasks: Result<List<TaskSummary>>? = null,
        val bots: Result<BotList>? = null,
        val botGroups: Result<BotGroupsState>? = null,
        val providers: Result<List<HostModelProvider>>? = null,
        val agentProviders: Result<Map<String, AgentProvidersConfig>>? = null,
    )

    /** Bound provider resolved for an agent with its upstream protocol and optional legacy main model. */
    data class BoundProvider(
        val provider: HostModelProvider,
        val protocol: ProviderProtocol,
        val mainModel: String,
    )

    /** Refreshes cached model providers from `providers.list`. */
    suspend fun refreshProviders() {
        if (!isOnline) return
        val startRev = synchronized(listRevisionLock) { providersRevision }
        runCatching { client.listProviders() }.onSuccess { loaded ->
            val shouldApply = synchronized(listRevisionLock) {
                if (providersRevision != startRev) {
                    false
                } else {
                    providersRevision += 1L
                    true
                }
            }
            if (shouldApply) {
                _state.update { it.copy(providers = loaded) }
            }
        }
    }

    /** Fetches the host's protocol converter in the background, for a provider that needs it. */
    fun prepareProtocolConverter() {
        scope.launch { client.prepareProtocolConverter() }
    }

    /** Refreshes cached agent-provider bindings from `agentProviders.listAll`. */
    suspend fun refreshAgentProviders() {
        if (!isOnline) return
        val startRev = synchronized(listRevisionLock) { agentProvidersRevision }
        runCatching { client.listAllAgentProviders() }.onSuccess { loaded ->
            val shouldApply = synchronized(listRevisionLock) {
                if (agentProvidersRevision != startRev) {
                    false
                } else {
                    agentProvidersRevision += 1L
                    true
                }
            }
            if (shouldApply) {
                _state.update { it.copy(agentProviders = loaded) }
            }
        }
    }

    fun providerById(providerId: String): HostModelProvider? =
        _state.value.providers.firstOrNull { it.id == providerId }

    fun agentProviderConfig(agentId: String): AgentProvidersConfig =
        _state.value.agentProviderConfig(agentId)

    fun isOfficialDisabled(agentId: String): Boolean =
        _state.value.isOfficialDisabled(agentId)

    fun boundProviders(agentId: String): List<BoundProvider> =
        _state.value.boundProviders(agentId)

    fun defaultProviderView(agentId: String): SessionProviderView? =
        _state.value.defaultProviderView(agentId)

    fun rememberAgentModelSelection(agentId: String, choice: AgentDefaultProviderChoice) {
        if (!choice.isProvider && isOfficialDisabled(agentId)) return
        scope.launch {
            runCatching { client.setAgentDefaultProvider(agentId, choice) }.onSuccess { updated ->
                if (updated != null) {
                    synchronized(listRevisionLock) { agentProvidersRevision += 1L }
                    _state.update { cur ->
                        cur.copy(agentProviders = cur.agentProviders + (agentId to updated))
                    }
                }
            }
        }
    }

    private fun publishCache() {
        val visibleAgents = hostCache.agents.filter { it.disabled != true && it.hidden != true }
        val limits = visibleAgents.flatMap { it.limits }
        _state.update {
            it.copy(
                sessions = hostCache.summaries.values.toList(),
                tasks = hostCache.tasks.values.toList(),
                bots = BotView.homeOrdered(hostCache.bots.values.toList()),
                botRequests = hostCache.botRequests.values.sortedByDescending { req -> req.updatedAt },
                botChannels = hostCache.botChannels,
                botPins = hostCache.botPins,
                botMemoryProposals = hostCache.botMemoryProposals,
                projects = hostCache.projects,
                noProject = hostCache.noProject,
                agents = visibleAgents,
                agentOptions = hostCache.agentOptions,
                prepared = hostCache.prepared,
                planLimits = limits,
                loaded = hostCache.loaded,
            )
        }
        readClockIfNeeded()
    }

    private fun learnClock(snapshot: SessionSnapshot, sentAtMs: Long) {
        val before = _state.value
        if (snapshot.hostNow != null) clockEpoch.set(before.connectionEpoch)
        val offset = clockOffsetAfter(before.clockOffsetMs, snapshot, sentAtMs, nowMs())
        if (offset == before.clockOffsetMs) return
        _state.update { it.copy(clockOffsetMs = offset) }
        runCatching { app?.syncWidgetsAndLiveNotifications() }
    }

    /**
     * Reads the computer's clock once a connection when a turn runs (including a running workflow
     * step), so lists and task timelines count elapsed time right before any session is opened.
     */
    private fun readClockIfNeeded() {
        val cur = _state.value
        val asked = clockEpoch.get()
        if (asked == cur.connectionEpoch || !isOnline) return
        val runningSessionId = cur.sessions
            .firstOrNull { it.prepared == null && it.status.isRunning }
            ?.id
            ?: cur.tasks.firstNotNullOfOrNull { task ->
                if (task.status != TaskStatus.RUNNING || task.archivedAt != null) {
                    null
                } else {
                    task.steps.firstOrNull { step ->
                        step.state == StepState.RUNNING &&
                            !step.sessionId.isNullOrBlank() &&
                            step.hostId.isNullOrBlank()
                    }?.sessionId
                }
            }
            ?: return
        if (!clockEpoch.compareAndSet(asked, cur.connectionEpoch)) return
        scope.launch { runCatching { client.snapshot(runningSessionId, from = Int.MAX_VALUE) } }
    }

    /** Loads a workflow task's step session summaries (`tasks.sessions`) on demand when missing. */
    fun ensureTaskSessionsLoaded(taskId: String, missingKey: String = "") {
        if (!isOnline || taskId.isBlank()) return
        val effectiveKey = "${_state.value.connectionEpoch}:$missingKey"
        if (taskSessionsLoadedKeys[taskId] == effectiveKey) return
        if (!taskSessionsInFlight.add(taskId)) return
        scope.launch {
            try {
                val loaded = runCatching { client.taskSessions(taskId) }.getOrNull() ?: return@launch
                taskSessionsLoadedKeys[taskId] = effectiveKey
                if (loaded.isNotEmpty()) {
                    _state.update { cur ->
                        val next = LinkedHashMap(cur.taskSessionsById)
                        for (s in loaded) next[s.id] = s
                        cur.copy(taskSessionsById = next)
                    }
                }
            } finally {
                taskSessionsInFlight.remove(taskId)
            }
        }
    }

    /** Records a task/session recovery RPC method as unsupported by this host after `unknown_method`. */
    fun markTaskMethodUnsupported(method: String) {
        if (method.isBlank()) return
        _state.update { cur ->
            if (method in cur.unsupportedTaskMethods) cur
            else cur.copy(unsupportedTaskMethods = cur.unsupportedTaskMethods + method)
        }
    }

    /** Populates cached lists for a simulated offline demo computer (debug demo mode only). */
    internal fun loadOfflineDemoLists(cached: CachedLists, lastOnlineAtMs: Long) {
        refreshJob?.cancel()
        refreshPending = false
        hostCache.loadCached(cached)
        publishCache()
        _state.update {
            it.copy(
                linkVisual = HostLinkVisual.Offline,
                reach = null,
                reachLabel = KettuStrings.t("Offline"),
                lastOnlineMs = lastOnlineAtMs,
                disconnectedAtMs = lastOnlineAtMs,
            )
        }
    }

    /** Records a freshly prepared session summary immediately, before its push event arrives. */
    fun holdPrepared(summary: SessionSummary, key: String) {
        hostCache.apply(HostEventMessage.SessionSummaryUpdated(summary))
        preparedKey = key
        publishCache()
    }

    /** Registers an active New Session screen claiming a prepared session for [key]. */
    fun claimPrepared(key: String) {
        preparedClaims[key] = (preparedClaims[key] ?: 0) + 1
    }

    /** Returns true when another screen besides the caller still claims a prepared session for [key]. */
    fun preparedClaimedByOthers(key: String): Boolean = (preparedClaims[key] ?: 0) > 1

    /** Releases a New Session screen's claim on [key], discarding the held prepared session once unreferenced. */
    fun releasePrepared(key: String) {
        val remaining = (preparedClaims[key] ?: 1) - 1
        if (remaining > 0) {
            preparedClaims[key] = remaining
            return
        }
        preparedClaims.remove(key)
        if (preparedKey != key) return
        preparedKey = null
        val held = hostCache.prepared ?: return
        hostCache.clearPrepared()
        publishCache()
        scope.launch { runCatching { client.discardSession(held.id) } }
    }

    /** Clears local prepared tracking after `sessions.create` adopts the prepared session. */
    fun adoptPrepared(sessionId: String) {
        if (hostCache.prepared?.id == sessionId) {
            hostCache.clearPrepared()
            preparedKey = null
            publishCache()
        }
    }

    /** Clears local prepared tracking when the host drops or rejects [sessionId] with `not_found`. */
    fun invalidatePrepared(sessionId: String) {
        if (hostCache.prepared?.id == sessionId) {
            hostCache.clearPrepared()
            preparedKey = null
            publishCache()
        }
    }

    fun sessionSummary(sessionId: String): SessionSummary? =
        hostCache.summaries[sessionId] ?: _state.value.taskSessionsById[sessionId]

    /** Latest known workflow tasks keyed by task id (from live sync, live events, or offline cache). */
    internal fun tasksById(): Map<String, TaskSummary> = hostCache.tasks

    /** True once `tasks.list` has succeeded on this connection, making task absence authoritative. */
    internal val hasAuthoritativeTasks: Boolean
        get() = hasLiveTasks

    /** True once `agents.list` has succeeded for this host, making agent and plan-limit absence authoritative. */
    internal val hasAuthoritativeAgents: Boolean
        get() = hasLiveAgents

    /** True when the paired computer explicitly forgot/removed this device and local caches were wiped. */
    internal val isDeviceForgotten: Boolean
        get() = currentKnownHost.wasRemoved || _state.value.closingReason?.forgetsDevice == true

    /** Whether the session's page is open, which shows it while the app is in front. */
    fun isShowing(sessionId: String): Boolean = sessionModels[sessionId]?.isOnScreen == true

    /** Cached per-host notification choices for synchronous checks such as Live Updates reduction. */
    val cachedNotificationChoices: NotificationChoices
        get() = notificationChoices ?: NotificationChoices()

    /**
     * This device's notification choices on this computer, read once and kept as Settings changes
     * them; the computer's defaults stand in while they cannot be read.
     */
    suspend fun notificationChoices(): NotificationChoices {
        notificationChoices?.let { return it }
        val link = remote ?: return NotificationChoices()
        return runCatching { link.notifications().choices }
            .onSuccess { notificationChoices = it }
            .onFailure {
                app?.crashReports?.log("notifications", "Could not read the notification choices: ${it.message}")
            }
            .getOrDefault(NotificationChoices())
    }

    private fun preloadNotificationChoicesIfNeeded() {
        if (notificationChoices != null || remote == null) return
        if (notificationChoicesPreloadJob?.isActive == true) return
        notificationChoicesPreloadJob = scope.launch {
            notificationChoices()
            if (notificationChoices != null) {
                runCatching { app?.syncWidgetsAndLiveNotifications() }
            }
        }
    }

    fun rememberNotificationChoices(choices: NotificationChoices) {
        notificationChoices = choices
        runCatching { app?.syncWidgetsAndLiveNotifications() }
    }

    /** Wakes the channel if offline and waits briefly for Online before dispatching a notification reply. */
    private suspend fun ensureOnlineForNotificationAction() {
        if (isOnline) return
        val ch = remote ?: return
        ch.retry()
        withTimeoutOrNull(NOTIFICATION_RECONNECT_WAIT_MS) {
            state.first { it.linkVisual == HostLinkVisual.Online }
        } ?: error("Computer offline")
    }

    /** Sends an inline notification question reply or concise option choice to this computer. */
    fun answerQuestionFromNotification(
        sessionId: String,
        requestId: String,
        answer: QuestionAnswer,
        onAccepted: () -> Unit = {},
        onSettled: () -> Unit = {},
        onNotSent: (String) -> Unit = { words -> app?.notifications?.showAnswerNotSent(id, sessionId, words) },
        onTypedUnused: (TypedAnswer) -> Unit = { app?.onTypedAnswerUnused(this, sessionId, requestId, it) },
    ): Boolean {
        val computerName = _state.value.name
        val typed = answer.text
        if (typed != null) {
            fun unused(why: TypedAnswer.Unused) = onTypedUnused(TypedAnswer(typed, why, computerName))
            var why = TypedAnswer.Unused.NOT_RECEIVED
            val accepted = answers.send(
                sessionId = sessionId,
                requestId = requestId,
                allows = false,
                call = {
                    ensureOnlineForNotificationAction()
                    try {
                        it.respondToQuestions(sessionId, requestId, listOf(answer))
                    } catch (e: Throwable) {
                        if (PendingSend.mayHaveArrived(e)) why = TypedAnswer.Unused.MAY_HAVE_ARRIVED
                        throw e
                    }
                },
                onAccepted = onAccepted,
                onSettled = onSettled,
                onFailed = { unused(why) },
                onGone = { unused(TypedAnswer.Unused.GONE) },
            )
            if (!accepted) {
                // Another answer is on its way; this one's notification has said all it has to.
                onAccepted()
                unused(why)
                onSettled()
            }
            return accepted
        }
        val didNotGet = {
            onNotSent(KettuStrings.tf("%@ didn't get your answer. Open the request to answer it.", computerName))
        }
        val accepted = answers.send(
            sessionId = sessionId,
            requestId = requestId,
            allows = false,
            call = {
                ensureOnlineForNotificationAction()
                it.respondToQuestions(sessionId, requestId, listOf(answer))
            },
            onAccepted = onAccepted,
            onSettled = onSettled,
            onFailed = { didNotGet() },
        )
        if (!accepted) {
            didNotGet()
            onSettled()
        }
        return accepted
    }

    /**
     * Answers a request from its notification. Allow once takes the option the computer offered
     * with the notification; Deny reads the request's own options first, since agents name them
     * differently. An answer that does not get through is said in a notification of its own.
     */
    fun answerFromNotification(
        sessionId: String,
        requestId: String,
        allowOptionId: String?,
        allow: Boolean,
        onAccepted: () -> Unit = {},
        onSettled: () -> Unit = {},
        onNotSent: (String) -> Unit = { words -> app?.notifications?.showAnswerNotSent(id, sessionId, words) },
    ) {
        // A notification or widget snapshot created before app lock or approval verification was
        // turned on may still offer Allow; enforce the live lock policy before sending.
        if (allow && app?.lock?.requiresUnlockToAllowExternally == true) {
            onNotSent(KettuStrings.t("Open Kettu to allow this request."))
            onSettled()
            return
        }
        val didNotGet = {
            onNotSent(KettuStrings.tf("%@ didn't get your answer. Open the request to answer it.", _state.value.name))
        }
        if (allow && allowOptionId != null) {
            val accepted = answers.send(
                sessionId = sessionId,
                requestId = requestId,
                allows = true,
                call = {
                    ensureOnlineForNotificationAction()
                    check(app?.lock?.requiresUnlockToAllowExternally != true)
                    it.respondToPermission(sessionId, requestId, allowOptionId)
                },
                onAccepted = onAccepted,
                onSettled = onSettled,
                onFailed = { didNotGet() },
            )
            if (!accepted) {
                didNotGet()
                onSettled()
            }
            return
        }
        if (answers.isSending(sessionId, requestId)) {
            didNotGet()
            onSettled()
            return
        }
        scope.launch {
            val request = try {
                ensureOnlineForNotificationAction()
                waitingRequest(sessionId, requestId)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                didNotGet()
                onSettled()
                return@launch
            }
            if (request == null) {
                onAccepted()
                app?.onRequestGone(this@HostModel, sessionId)
                onSettled()
                return@launch
            }
            val decision = if (allow) "allow_once" else "reject_once"
            if ((allow && app?.lock?.requiresUnlockToAllowExternally == true) ||
                answerCall(sessionId, request, decision, emptyMap()) == null
            ) {
                didNotGet()
                onSettled()
                return@launch
            }
            val accepted = answers.answer(
                sessionId = sessionId,
                request = request,
                decision = decision,
                onAccepted = onAccepted,
                onSettled = onSettled,
                onFailed = { didNotGet() },
            )
            if (!accepted) {
                didNotGet()
                onSettled()
            }
        }
    }

    /** The request [requestId] names while it still waits: from the session's thread, else read from the computer. */
    private suspend fun waitingRequest(sessionId: String, requestId: String): ThreadRequest? {
        sessionModels[sessionId]?.state?.value?.waitingRequests
            ?.firstOrNull { it.answerKey == requestId }
            ?.let { return it }
        val read = client.requests(sessionId)
        return waitingRequests(read.entries.map { ThreadEntry.fromJson(it) }).firstOrNull { it.answerKey == requestId }
    }

    /** Returns the latest non-blank agent message markdown if this session's thread is in memory. */
    fun cachedLastAgentMessage(sessionId: String): String? {
        val entries = sessionModels[sessionId]?.state?.value?.entries ?: return null
        for (i in entries.lastIndex downTo 0) {
            val agent = entries[i] as? ThreadEntry.Agent ?: continue
            val text = agent.entry.markdown.trim()
            if (text.isNotEmpty()) return text
        }
        return null
    }

    /** 获取或创建会话状态模型，按上限与 TTL 淘汰过期模型并限制离屏常驻线程数。 */
    fun sessionModel(sessionId: String): SessionModel {
        val existing = sessionModels[sessionId]
        if (existing != null) return existing
        val created = SessionModel(SessionRef(id, sessionId), this, nowMs = nowMs)
        sessionModels[sessionId] = created
        trimOldSessionModels()
        return created
    }

    /** What a Bot chat's composer holds before the chat has a session, the same for every visit. */
    fun botComposer(botId: String, chatId: String): BotComposerController {
        val key = botDraftKey(botId, chatId)
        return botComposers.getOrPut(key) { BotComposerController(botId, this, nowMs = nowMs, draftKey = key) }
    }

    private fun botDraftKey(botId: String, chatId: String): String = "bot-chat:$botId:$chatId"

    private fun forgetBotComposer(botId: String, chatId: String) {
        val key = botDraftKey(botId, chatId)
        botComposers.remove(key)?.dispose() ?: saveDraft(key, SessionDraft())
    }

    /** 已缓存的会话模型数量（仅供测试断言淘汰上限）。 */
    internal fun cachedSessionModelCount(): Int = sessionModels.size

    /** 清理已过期或超出上限的离屏会话模型，并释放多余离屏会话的线程内存以抑制长时间使用后的堆增长。 */
    internal fun trimOldSessionModels() {
        val now = nowMs()
        // 1. 先移除超过 TTL 的已关闭闲置模型
        val expiredKeys = sessionModels.entries
            .filter {
                !it.value.isOnScreen &&
                    !it.value.holdsUnsentWork &&
                    it.value.lastClosedAtMs > 0L &&
                    now - it.value.lastClosedAtMs > STALE_SESSION_TTL_MS
            }
            .map { it.key }
        expiredKeys.forEach { removeSessionModel(it, releaseIdleThread = true) }

        // 2. 若总数仍超过上限，按最早关闭顺序淘汰离屏闲置模型
        if (sessionModels.size > MAX_RETAINED_SESSION_MODELS) {
            val evictable = sessionModels.entries
                .filter { !it.value.isOnScreen && !it.value.holdsUnsentWork && it.value.lastClosedAtMs > 0L }
                .sortedBy { it.value.lastClosedAtMs }
            var excess = sessionModels.size - MAX_RETAINED_SESSION_MODELS
            for (entry in evictable) {
                if (excess <= 0) break
                removeSessionModel(entry.key, releaseIdleThread = true)
                excess--
            }
        }

        // 3. 限制离屏会话仍保留在内存中的 ThreadState 数量（超过上限时释放最旧关闭会话的线程体）
        val residentOffscreen = sessionModels.values
            .filter { !it.isOnScreen && !it.holdsUnsentWork && it.lastClosedAtMs > 0L && it.state.value.thread != null }
            .sortedBy { it.lastClosedAtMs }
        val toRelease = residentOffscreen.size - MAX_RESIDENT_OFFSCREEN_THREADS
        if (toRelease > 0) {
            for (idx in 0 until toRelease) {
                residentOffscreen[idx].releaseThreadIfIdle()
            }
        }
    }

    fun readCachedThread(sessionId: String): CachedThread? = deviceCache?.thread(sessionId, id)

    fun readDraft(sessionId: String): SessionDraft? = drafts?.read(id, sessionId)

    fun saveDraft(sessionId: String, draft: SessionDraft) {
        if (savesDrafts) drafts?.save(id, sessionId, draft)
    }

    /** Keeps a session still on screen from saving drafts again once they are removed with the computer. */
    fun stopSavingDrafts() {
        savesDrafts = false
    }

    fun cacheThread(thread: ThreadState) {
        deviceCache?.save(thread, id)
    }

    /** 仅在用户注视电脑仪表盘或负载详情页时申请 `host.load.watch` 租约并按协议定期续约，离开即退订。 */
    fun startWatchingLoad() {
        loadWatchCount++
        if (loadWatchCount == 1) {
            loadRenewJob = scope.launch {
                runCatching { client.watchLoad() }.onSuccess { recordLoad(it.load) }
                val renewMs = (HostLoadProtocol.RENEW_SECONDS * 1000.0).toLong().coerceAtLeast(5_000L)
                while (isActive) {
                    delay(renewMs)
                    if (!isOnline) continue
                    runCatching { client.watchLoad() }.onSuccess { recordLoad(it.load) }
                }
            }
        }
    }

    fun stopWatchingLoad() {
        loadWatchCount = (loadWatchCount - 1).coerceAtLeast(0)
        if (loadWatchCount == 0) {
            loadRenewJob?.cancel()
            loadRenewJob = null
            scope.launch { runCatching { client.unwatchLoad() } }
        }
    }

    /** Number of `(projectPath, watcher)` keys with active or queued Git watch/unwatch jobs (internal for testing). */
    internal fun activeGitWatchOperationCount(): Int = synchronized(gitWatchLock) {
        gitWatchTails.size
    }

    /**
     * Reads `git.status` with an optional [watcher] token on this host's long-lived [scope],
     * serialized per `(projectPath, watcher)` key against [unwatchGit] so closing a screen while
     * `git.status` is still in flight cannot deliver `git.unwatch` ahead of the watch registration.
     */
    internal fun watchGitStatusAsync(
        projectPath: String,
        watcher: String? = null,
        shouldSend: () -> Boolean = { true },
    ): Deferred<Result<GitStatus>> {
        val result = CompletableDeferred<Result<GitStatus>>()
        val key = GitWatchKey(projectPath, watcher)
        val job = synchronized(gitWatchLock) {
            if (!scope.isActive) {
                result.cancel(CancellationException("Host scope is stopped"))
                return result
            }
            val previousJob = gitWatchTails[key]
            val nextJob = scope.launch(start = CoroutineStart.LAZY) {
                try {
                    var prev = previousJob
                    prev?.join()
                    prev = null
                    if (!shouldSend()) {
                        result.cancel(CancellationException("Git watch cancelled before dispatch"))
                        return@launch
                    }
                    val outcome = try {
                        Result.success(client.rpcGitStatus(projectPath, watcher = watcher))
                    } catch (e: CancellationException) {
                        throw e
                    } catch (t: Throwable) {
                        Result.failure(t)
                    }
                    result.complete(outcome)
                } catch (e: CancellationException) {
                    result.cancel(e)
                    throw e
                }
            }
            gitWatchTails[key] = nextJob
            nextJob
        }
        job.invokeOnCompletion { cause ->
            synchronized(gitWatchLock) {
                if (gitWatchTails[key] === job) {
                    gitWatchTails.remove(key)
                }
            }
            if (!result.isCompleted) {
                result.cancel(
                    cause as? CancellationException
                        ?: CancellationException("Git watch status cancelled", cause),
                )
            }
        }
        job.start()
        return result
    }

    /** Convenience suspending wrapper around [watchGitStatusAsync]. */
    suspend fun watchGitStatus(projectPath: String, watcher: String? = null): GitStatus =
        watchGitStatusAsync(projectPath, watcher).await().getOrThrow()

    /**
     * Releases a host-side Git watcher (`git.unwatch`) on this host's long-lived [scope] so
     * panel disposal or target switches reliably unregister the watcher after the screen's
     * composition scope has been cancelled.
     *
     * Runs strictly after any in-flight operation for the same `(projectPath, watcher)` key so an
     * immediate exit cannot send `git.unwatch` before an in-flight `git.status` finishes registering.
     */
    fun unwatchGit(projectPath: String, watcher: String? = null): Job? {
        if (projectPath.isBlank()) return null
        val key = GitWatchKey(projectPath, watcher)
        val job = synchronized(gitWatchLock) {
            if (!scope.isActive) return null
            val previousJob = gitWatchTails[key]
            val nextJob = scope.launch(start = CoroutineStart.LAZY) {
                var prev = previousJob
                prev?.join()
                prev = null
                try {
                    client.rpcGitUnwatch(projectPath, watcher = watcher)
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Throwable) {
                    // Best-effort cleanup; the host also releases watches when the link drops.
                }
            }
            gitWatchTails[key] = nextJob
            nextJob
        }
        job.invokeOnCompletion {
            synchronized(gitWatchLock) {
                if (gitWatchTails[key] === job) {
                    gitWatchTails.remove(key)
                }
            }
        }
        job.start()
        return job
    }

    fun archiveSession(
        sessionId: String,
        cascadeChildren: Boolean = true,
        showUndoToast: Boolean = true,
    ) {
        val currentSummary = _state.value.sessions.firstOrNull { it.id == sessionId }
        val restoreScope = if (currentSummary?.isPinned == true) {
            currentSummary.pinScope ?: PinScope.GLOBAL
        } else {
            null
        }
        val restoreScratch = currentSummary?.scratch == true
        val at = System.currentTimeMillis().toDouble()
        hostCache.archiveNow(sessionId, subSessions = cascadeChildren, at = at)
        publishCache()
        if (showUndoToast) {
            app?.showToast(
                message = KettuStrings.t("Session archived"),
                actionLabel = KettuStrings.t("Undo"),
                onAction = {
                    unarchiveSession(
                        sessionId = sessionId,
                        restorePinScope = restoreScope,
                        scratch = restoreScratch,
                    )
                },
            )
        }
        scope.launch {
            runCatchingActive {
                client.archive(sessionId, subSessions = cascadeChildren)
                hostCache.archiveSettled(sessionId, at = at, archived = true)
                app?.notifications?.cancelForSession(id, sessionId)
                publishCache()
                persistLists()
                refreshAll()
            }.onFailure {
                hostCache.archiveSettled(sessionId, at = at, archived = false)
                publishCache()
                reportActionError(it.message)
            }
        }
    }

    fun unarchiveSession(
        sessionId: String,
        restorePinScope: PinScope? = null,
        scratch: Boolean = false,
    ) {
        scope.launch {
            runCatchingActive {
                client.unarchive(sessionId)
                if (restorePinScope != null) {
                    val supportsSidebar = _state.value.supportsSidebarPins
                    val safeScope = when {
                        restorePinScope == PinScope.SIDEBAR && !supportsSidebar -> PinScope.GLOBAL
                        restorePinScope == PinScope.PROJECT && scratch && !supportsSidebar -> PinScope.GLOBAL
                        else -> restorePinScope
                    }
                    runCatchingActive {
                        client.pin(
                            sessionId = sessionId,
                            pinned = true,
                            scope = safeScope,
                            sidebarPins = supportsSidebar,
                            scratch = scratch,
                        )
                    }
                }
                refreshAll()
            }.onFailure { reportActionError(it.message) }
        }
    }

    private fun nextDeleteToken(): Double = synchronized(pendingDeleteLock) {
        val now = System.nanoTime().toDouble()
        val next = if (now > lastDeleteToken) now else Math.nextUp(lastDeleteToken)
        lastDeleteToken = next
        next
    }

    private fun recordPendingDeleteDrafts(sessionId: String, token: Double, sessionIds: Set<String>) {
        val targets = if (sessionIds.isEmpty()) setOf(sessionId) else sessionIds + sessionId
        synchronized(pendingDeleteLock) {
            val previous = pendingSessionDeleteDrafts[sessionId]
            val merged = if (previous != null) previous.sessionIds + targets else targets
            pendingSessionDeleteDrafts[sessionId] = PendingSessionDeleteDrafts(
                token = token,
                sessionIds = merged,
            )
        }
    }

    private fun consumePendingDeleteDrafts(sessionId: String, token: Double): Set<String>? =
        synchronized(pendingDeleteLock) {
            val pending = pendingSessionDeleteDrafts[sessionId] ?: return@synchronized null
            if (pending.token != token) return@synchronized null
            pendingSessionDeleteDrafts.remove(sessionId)
            pending.sessionIds
        }

    private fun clearPendingDeleteDrafts() {
        synchronized(pendingDeleteLock) {
            pendingSessionDeleteDrafts.clear()
        }
    }

    fun deleteSession(sessionId: String) {
        val token = deleteSessionNow(sessionId)
        deleteSessionWithToken(sessionId, token)
    }

    /** Holds a session tree in cache while its dust-dissolve sweep plays. */
    fun holdDeleteSession(sessionId: String): Pair<Double, Set<String>> {
        val token = nextDeleteToken()
        val ids = hostCache.holdDelete(sessionId, at = token)
        recordPendingDeleteDrafts(sessionId, token, ids)
        return token to ids
    }

    /** Commits removal of a held session tree once the dust sweep passes the row. */
    fun commitDeleteSession(sessionId: String, token: Double) {
        val removed = hostCache.commitDelete(sessionId, at = token)
        if (removed.isEmpty()) return
        sessionOutputsCache.removeAll(removed)
        for (sid in removed) {
            removeSessionModel(sid)
            shownSessionIds.remove(sid)
            app?.notifications?.cancelForSession(id, sid)
            app?.onLiveSessionForgotten(id, sid)
        }
        publishCache()
        persistLists()
        runCatching { app?.syncWidgetsAndLiveNotifications() }
    }

    /** Immediately removes a session tree optimistically and returns its settle token. */
    fun deleteSessionNow(sessionId: String): Double {
        val token = nextDeleteToken()
        val removed = hostCache.deleteNow(sessionId, at = token)
        recordPendingDeleteDrafts(sessionId, token, removed)
        sessionOutputsCache.removeAll(removed)
        for (sid in removed) {
            removeSessionModel(sid)
            shownSessionIds.remove(sid)
            app?.notifications?.cancelForSession(id, sid)
            app?.onLiveSessionForgotten(id, sid)
        }
        publishCache()
        persistLists()
        runCatching { app?.syncWidgetsAndLiveNotifications() }
        return token
    }

    /** Settles a pending session deletion after RPC response, clearing drafts only once confirmed. */
    fun settleDeleteSession(sessionId: String, token: Double, deleted: Boolean) {
        hostCache.deleteSettled(sessionId, at = token, deleted = deleted)
        val pendingDraftIds = consumePendingDeleteDrafts(sessionId, token)
        if (deleted && pendingDraftIds != null) {
            for (sid in pendingDraftIds) {
                removeSessionModel(sid)
                saveDraft(sid, SessionDraft())
            }
        }
        publishCache()
        persistLists()
        runCatching { app?.syncWidgetsAndLiveNotifications() }
    }

    /** Executes the host `sessions.delete` RPC bound to a hold/commit [token]. */
    fun deleteSessionWithToken(sessionId: String, token: Double, onFailed: () -> Unit = {}) {
        scope.launch {
            runCatching {
                client.delete(sessionId)
            }.onSuccess {
                settleDeleteSession(sessionId, token, deleted = true)
            }.onFailure { err ->
                if (err is CancellationException) throw err
                settleDeleteSession(sessionId, token, deleted = false)
                onFailed()
                reportActionError(err.message)
            }
        }
    }

    /** Holds a workflow task and its step sessions while dust sweep plays. */
    fun holdDeleteTask(taskId: String): Pair<Double, Set<String>> {
        val token = System.nanoTime().toDouble()
        val steps = hostCache.holdDeleteTask(taskId, at = token)
        return token to steps
    }

    /** Commits removal of a held workflow task once the dust sweep passes the row. */
    fun commitDeleteTask(taskId: String, token: Double) {
        val steps = hostCache.commitDeleteTask(taskId, at = token)
        sessionOutputsCache.removeAll(steps)
        for (sid in steps) {
            removeSessionModel(sid)
            shownSessionIds.remove(sid)
            app?.notifications?.cancelForSession(id, sid)
            app?.onLiveSessionForgotten(id, sid)
        }
        publishCache()
        persistLists()
        runCatching { app?.syncWidgetsAndLiveNotifications() }
    }

    /** Immediately removes a workflow task optimistically and returns its settle token. */
    fun deleteTaskNow(taskId: String): Double {
        val token = System.nanoTime().toDouble()
        val steps = hostCache.deleteTaskNow(taskId, at = token)
        sessionOutputsCache.removeAll(steps)
        for (sid in steps) {
            removeSessionModel(sid)
            shownSessionIds.remove(sid)
            app?.notifications?.cancelForSession(id, sid)
            app?.onLiveSessionForgotten(id, sid)
        }
        publishCache()
        persistLists()
        runCatching { app?.syncWidgetsAndLiveNotifications() }
        return token
    }

    /** Settles a pending workflow task deletion after RPC response, restoring on failure. */
    fun settleDeleteTask(taskId: String, token: Double, deleted: Boolean) {
        hostCache.deleteTaskSettled(taskId, at = token, deleted = deleted)
        publishCache()
        persistLists()
        runCatching { app?.syncWidgetsAndLiveNotifications() }
    }

    /** Executes the host `tasks.delete` RPC bound to a hold/commit [token]. */
    fun deleteTaskWithToken(taskId: String, token: Double, onFailed: () -> Unit = {}) {
        scope.launch {
            runCatching {
                client.rpcDeleteTask(taskId)
                settleDeleteTask(taskId, token, deleted = true)
            }.onFailure {
                settleDeleteTask(taskId, token, deleted = false)
                onFailed()
                reportActionError(it.message)
            }
        }
    }

    fun deleteTask(taskId: String) {
        val token = deleteTaskNow(taskId)
        deleteTaskWithToken(taskId, token)
    }

    fun togglePinTask(taskId: String, pinned: Boolean) {
        pinTask(taskId, if (pinned) PinScope.GLOBAL else null)
    }

    /**
     * Pins [taskId] at [scope] (or unpins when [scope] is null).
     * Applies optimistically and rolls back with an error notice if the host refuses.
     * Without `sidebarPins`, never sends `pinScope` and refuses `"sidebar"` / `"project"`.
     */
    fun pinTask(taskId: String, scope: PinScope?): PinSnapshot? {
        val stateNow = _state.value
        val task = stateNow.tasks.firstOrNull { it.id == taskId }
        val supportsSidebar = stateNow.supportsSidebarPins
        if (scope != null && !supportsSidebar && scope != PinScope.GLOBAL) return null

        val pinned = scope != null
        val wireScope = if (pinned && supportsSidebar) scope else null
        val nextAt = if (pinned) stateNow.hostNow() else null
        val nextStoredScope = if (pinned) (wireScope ?: PinScope.GLOBAL) else null
        val prev = hostCache.setTaskPin(taskId, pinnedAt = nextAt, pinScope = nextStoredScope)
        if (prev != null) {
            publishCache()
        }
        this.scope.launch {
            runCatching {
                client.rpcUpdateTask(
                    taskId = taskId,
                    pinned = pinned,
                    pinScope = wireScope,
                    sidebarPins = supportsSidebar,
                )
                persistLists()
                refreshAll()
            }.onFailure { err ->
                if (prev != null) {
                    hostCache.setTaskPin(taskId, pinnedAt = prev.pinnedAt, pinScope = prev.pinScope)
                    publishCache()
                }
                reportActionError(err.message)
            }
        }
        return prev ?: PinSnapshot(task?.pinnedAt, task?.pinScope)
    }

    fun archiveTask(
        taskId: String,
        archived: Boolean = true,
        showUndoToast: Boolean = archived,
    ) {
        val at = if (archived) System.currentTimeMillis().toDouble() else null
        val prev = hostCache.setTaskArchived(taskId, archivedAt = at, clearPin = archived)
        val restoreScope = if (archived && prev?.second?.isPinned == true) {
            prev.second.pinScope ?: PinScope.GLOBAL
        } else {
            null
        }
        if (prev != null) {
            publishCache()
        }
        if (archived && showUndoToast) {
            app?.showToast(
                message = KettuStrings.t("Archived"),
                actionLabel = KettuStrings.t("Undo"),
                onAction = { unarchiveTask(taskId, restorePinScope = restoreScope) },
            )
        }
        scope.launch {
            runCatching {
                client.rpcUpdateTask(taskId = taskId, archived = archived)
                persistLists()
                refreshAll()
            }.onFailure { err ->
                if (prev != null) {
                    hostCache.setTaskArchived(taskId, archivedAt = prev.first, clearPin = false)
                    hostCache.setTaskPin(taskId, pinnedAt = prev.second.pinnedAt, pinScope = prev.second.pinScope)
                    publishCache()
                }
                reportActionError(err.message)
            }
        }
    }

    fun unarchiveTask(taskId: String, restorePinScope: PinScope? = null) {
        scope.launch {
            runCatching {
                client.rpcUpdateTask(taskId = taskId, archived = false)
                if (restorePinScope != null) {
                    val supportsSidebar = _state.value.supportsSidebarPins
                    val wireScope = if (supportsSidebar) restorePinScope else null
                    runCatching {
                        client.rpcUpdateTask(
                            taskId = taskId,
                            pinned = true,
                            pinScope = wireScope,
                            sidebarPins = supportsSidebar,
                        )
                    }
                }
                refreshAll()
            }.onFailure { reportActionError(it.message) }
        }
    }

    fun markTaskUnread(taskId: String, unread: Boolean) {
        scope.launch {
            runCatching {
                client.rpcUpdateTask(taskId = taskId, unread = unread)
                refreshAll()
            }.onFailure { reportActionError(it.message) }
        }
    }

    /** Optimistically reorders a project in desktop sidebar order via `projects.move`. */
    fun moveProject(path: String, before: String?) {
        if (!hostCache.moveProject(path, before)) return
        publishCache()
        persistLists()
        scope.launch {
            runCatching {
                client.rpcMoveProject(path, before)
            }.onFailure {
                refreshAll()
                reportActionError(it.message)
            }
        }
    }

    /** Removes a project from Kettu on this host (folder stays on disk) and refreshes lists. */
    suspend fun removeProject(path: String): Result<Unit> = runCatchingActive {
        client.rpcRemoveProject(path)
        refreshAll()
    }

    /**
     * Removes a project on [HostModel]'s persistent scope so dismissing the confirmation dialog
     * never cancels the in-flight RPC or surfaces a composition cancellation error. Runs
     * [onRemoved] only while the caller's originating page/sheet and navigation place are still on top.
     */
    fun removeProjectAsync(
        path: String,
        isOriginStillShowing: () -> Boolean = { true },
        onRemoved: () -> Unit = {},
    ) {
        val hostApp = app
        val originPlace = hostApp?.currentNavigationPlace()
        scope.launch {
            removeProject(path)
                .onSuccess {
                    val canApply = if (hostApp != null && originPlace != null) {
                        shouldApplyDeferredNavigation(
                            origin = originPlace,
                            current = hostApp.currentNavigationPlace(),
                            originStillShowing = isOriginStillShowing(),
                        )
                    } else {
                        isOriginStillShowing()
                    }
                    if (canApply) {
                        onRemoved()
                    }
                }
                .onFailure { reportActionError(it.message) }
        }
    }

    /** Marks every unread session/task in a project (or No project) as read. */
    fun markProjectAllRead(projectPath: String?, scratchOnly: Boolean = false) {
        val snap = _state.value
        val unreadSessionIds = snap.sessions.filter { s ->
            s.prepared == null &&
                !snap.isSessionArchived(s.id) &&
                s.attention == SessionAttention.UNREAD &&
                (if (scratchOnly) s.scratch else (!s.scratch && s.projectPath == projectPath))
        }.map { it.id }
        val unreadTaskIds = if (scratchOnly) emptyList() else snap.tasks.filter { t ->
            t.archivedAt == null && t.unread && t.projectPath == projectPath
        }.map { it.id }
        if (unreadSessionIds.isEmpty() && unreadTaskIds.isEmpty()) return
        scope.launch {
            coroutineScope {
                unreadSessionIds.map { sid -> async { runCatching { client.markUnread(sid, false) } } }
                    .forEach { it.await() }
                unreadTaskIds.map { tid -> async { runCatching { client.rpcUpdateTask(tid, unread = false) } } }
                    .forEach { it.await() }
            }
            refreshAll()
        }
    }

    fun togglePinSession(sessionId: String, pinned: Boolean) {
        pinSession(sessionId, if (pinned) PinScope.GLOBAL else null)
    }

    /**
     * Pins [sessionId] at [scope] (or unpins when [scope] is null).
     * Applies optimistically and rolls back with an error notice if the host refuses.
     * Without `sidebarPins`, never sends `"sidebar"` (or `"project"` for scratch sessions).
     */
    fun pinSession(sessionId: String, scope: PinScope?): PinSnapshot? {
        val stateNow = _state.value
        val summary = stateNow.sessions.firstOrNull { it.id == sessionId }
        val supportsSidebar = stateNow.supportsSidebarPins
        val isScratch = summary?.scratch == true
        if (scope == PinScope.SIDEBAR && !supportsSidebar) return null
        if (scope == PinScope.PROJECT && isScratch && !supportsSidebar) return null

        val pinned = scope != null
        val nextAt = if (pinned) stateNow.hostNow() else null
        val prev = hostCache.setSessionPin(sessionId, pinnedAt = nextAt, pinScope = scope)
        if (prev != null) {
            publishCache()
        }
        this.scope.launch {
            runCatching {
                client.pin(
                    sessionId = sessionId,
                    pinned = pinned,
                    scope = scope,
                    sidebarPins = supportsSidebar,
                    scratch = isScratch,
                )
                persistLists()
                refreshAll()
            }.onFailure { err ->
                if (prev != null) {
                    hostCache.setSessionPin(sessionId, pinnedAt = prev.pinnedAt, pinScope = prev.pinScope)
                    publishCache()
                }
                reportActionError(err.message)
            }
        }
        return prev ?: PinSnapshot(summary?.pinnedAt, summary?.pinScope)
    }

    /**
     * Pins a project (`path != null`) or No project (`path == null`) at [scope]
     * (`PinScope.GLOBAL` or `PinScope.SIDEBAR`), or unpins when [scope] is null.
     * Applies optimistically and rolls back with an error notice if the host refuses.
     * Without `sidebarPins`, never sends `scope` and refuses `"sidebar"`.
     */
    fun pinProject(path: String?, scope: PinScope?): PinSnapshot? {
        val stateNow = _state.value
        val supportsSidebar = stateNow.supportsSidebarPins
        if (scope == PinScope.PROJECT) return null
        if (scope == PinScope.SIDEBAR && !supportsSidebar) return null

        val pinned = scope != null
        val wireScope = if (pinned && supportsSidebar) scope else null
        val nextAt = if (pinned) stateNow.hostNow() else null
        val nextStoredScope = if (pinned) (wireScope ?: PinScope.GLOBAL) else null
        val prev = hostCache.setProjectPin(path, pinnedAt = nextAt, pinScope = nextStoredScope)
        if (prev != null) {
            publishCache()
        }
        this.scope.launch {
            runCatching {
                client.rpcPinProject(
                    path = path,
                    pinned = pinned,
                    scope = wireScope,
                    sidebarPins = supportsSidebar,
                )
                persistLists()
                refreshAll()
            }.onFailure { err ->
                if (prev != null) {
                    hostCache.setProjectPin(path, pinnedAt = prev.pinnedAt, pinScope = prev.pinScope)
                    publishCache()
                }
                reportActionError(err.message)
            }
        }
        return prev
    }

    /**
     * Pins [botId] at [scope] (`PinScope.GLOBAL` or `PinScope.SIDEBAR`) or unpins when [scope] is null.
     * - With `sidebarPins`: sends `bots.pin` optimistically (with rollback on failure) and drops
     *   any legacy phone-only Bot pin mark.
     * - Without `sidebarPins`: never calls `bots.pin`; rejects `"sidebar"` and stores computer-level
     *   Bot pins in phone-local preferences as before.
     */
    fun pinBot(botId: String, scope: PinScope?): Pair<BotPin?, Boolean>? {
        val stateNow = _state.value
        val supportsSidebar = stateNow.supportsSidebarPins
        if (scope == PinScope.PROJECT) return null
        val prevHostPin = stateNow.botPins[botId]
        val hadLocalPin = app?.isBotLocallyPinned(id, botId) == true

        if (!supportsSidebar) {
            if (scope == PinScope.SIDEBAR) return null
            app?.setBotPinned(id, botId, pinned = scope != null)
            return prevHostPin to hadLocalPin
        }

        val pinned = scope != null
        val nextPin = if (pinned) {
            BotPin(
                pinnedAt = stateNow.hostNow(),
                pinScope = if (scope == PinScope.SIDEBAR) PinScope.SIDEBAR else null,
            )
        } else {
            null
        }
        hostCache.setBotPin(botId, nextPin)
        publishCache()
        if (hadLocalPin) {
            app?.setBotPinned(id, botId, pinned = false)
        }
        this.scope.launch {
            runCatching {
                client.rpcPinBot(
                    botId = botId,
                    pinned = pinned,
                    scope = scope,
                    sidebarPins = true,
                )
                persistLists()
                refreshAll()
            }.onFailure { err ->
                hostCache.setBotPin(botId, prevHostPin)
                publishCache()
                if (hadLocalPin) {
                    app?.setBotPinned(id, botId, pinned = true)
                }
                reportActionError(err.message)
            }
        }
        return prevHostPin to hadLocalPin
    }

    /** Restores a Bot's previous pin state after an Undo action. */
    fun restoreBotPin(botId: String, previousHostPin: BotPin?, hadLocalPin: Boolean) {
        val supportsSidebar = _state.value.supportsSidebarPins
        if (!supportsSidebar) {
            app?.setBotPinned(id, botId, pinned = hadLocalPin)
            return
        }
        val restoreScope = when {
            previousHostPin != null -> if (previousHostPin.isGlobal) PinScope.SIDEBAR else PinScope.GLOBAL
            hadLocalPin -> PinScope.GLOBAL
            else -> null
        }
        pinBot(botId, restoreScope)
    }

    fun markSessionUnread(sessionId: String, unread: Boolean) {
        scope.launch {
            runCatching {
                client.markUnread(sessionId, unread)
                refreshAll()
            }.onFailure { reportActionError(it.message) }
        }
    }

    fun renameSession(sessionId: String, title: String) {
        scope.launch {
            runCatching {
                client.rename(sessionId, title.ifBlank { null })
                refreshAll()
            }.onFailure { reportActionError(it.message) }
        }
    }

    // ------------------------------------------------------------------------
    // 远程更新全生命周期控制（与桌面端 #2999 和 iOS HostAdminModel 严格对齐）
    // ------------------------------------------------------------------------

    /** 安排一次异步主机详情与更新状态拉取，用于首连或重启重连后的版本和解。 */
    fun scheduleUpdateAdminRefresh() {
        updateAdminRefreshJob?.cancel()
        updateAdminRefreshJob = scope.launch {
            refreshUpdateAdminState()
        }
    }

    /** Updates the cached host `cloud.enabled` flag in [HostUiState]. */
    fun applyCloudEnabled(enabled: Boolean) {
        _state.update { cur -> if (cur.cloudEnabled == enabled) cur else cur.copy(cloudEnabled = enabled) }
    }

    /** Updates cached host settings (`cloud.enabled`, `general.defaultAgent`, `disabledAgents`) in [HostUiState]. */
    fun applyHostSettings(settings: HostSettings) {
        val normalizedDefault = settings.general.defaultAgent?.trim()?.takeIf { it.isNotEmpty() }
        val normalizedDisabled = settings.disabledAgents
            .mapNotNull { it.trim().takeIf { id -> id.isNotEmpty() } }
            .toSet()
        _state.update { cur ->
            if (cur.cloudEnabled == settings.cloudEnabled &&
                cur.defaultAgentId == normalizedDefault &&
                cur.disabledAgentIds == normalizedDisabled &&
                cur.hostSettingsLoaded
            ) {
                cur
            } else {
                cur.copy(
                    cloudEnabled = settings.cloudEnabled,
                    defaultAgentId = normalizedDefault,
                    disabledAgentIds = normalizedDisabled,
                    hostSettingsLoaded = true,
                )
            }
        }
    }

    /** Updates the cached host diagnostics status in [HostUiState]. */
    fun applyDiagnosticsStatus(status: HostDiagnosticsStatus) {
        _state.update { cur -> cur.copy(diagnosticsStatus = status) }
    }

    /** Refreshes cached host settings (`cloud.enabled`, `general.defaultAgent`, `disabledAgents`) from `settings.get`. */
    suspend fun refreshHostSettings(): HostSettings? {
        if (!isOnline) return null
        val settings = runCatching { client.hostSettings() }.getOrNull() ?: return null
        applyHostSettings(settings)
        return settings
    }

    /** Refreshes the host's `cloud.enabled` setting from `settings.get`. */
    suspend fun refreshCloudEnabled(): Boolean {
        return refreshHostSettings()?.cloudEnabled ?: _state.value.cloudEnabled
    }

    /** Refreshes plugin `@` mention & link-card declarations from `plugins.refs` (ignored on older hosts). */
    suspend fun refreshPluginRefs(): List<PluginRefSource> {
        if (!isOnline) return _state.value.pluginRefSources
        val refs = runCatching { client.pluginRefs() }.getOrNull() ?: return _state.value.pluginRefSources
        _state.update { cur -> if (cur.pluginRefSources == refs) cur else cur.copy(pluginRefSources = refs) }
        return refs
    }

    /** 刷新主机插件与用户目录提供的 Kettu 斜杠命令（旧宿主不支持时静默忽略）。 */
    suspend fun refreshKettuCommands(): List<KettuCommand> {
        if (!isOnline) return _state.value.kettuCommands
        val commands = runCatching { client.kettuCommands() }.getOrNull() ?: return _state.value.kettuCommands
        _state.update { cur -> if (cur.kettuCommands == commands) cur else cur.copy(kettuCommands = commands) }
        return commands
    }

    /** Returns the cached open desktop browser tabs for [sessionId]. */
    fun browserTabs(sessionId: String): List<SessionBrowserTab> = browserTabsTracker.tabs(sessionId)

    /** Ensures open browser tabs for [sessionId] have been fetched at least once on the current connection. */
    fun ensureBrowserTabs(sessionId: String) {
        if (!isOnline || !browserTabsTracker.isSupported || browserTabsTracker.isLoaded(sessionId)) return
        refreshBrowserTabs(sessionId)
    }

    /** Refreshes open desktop browser tabs for [sessionId] via `browser.tabs`, degrading silently on older hosts. */
    fun refreshBrowserTabs(sessionId: String) {
        if (!isOnline) return
        val token = browserTabsTracker.beginFetch(sessionId) ?: return
        scope.launch {
            try {
                val tabs = client.browserTabs(sessionId)
                if (browserTabsTracker.applyFetchSuccess(sessionId, token, tabs)) {
                    _state.update { it.copy(browserTabsBySession = browserTabsTracker.snapshot()) }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (err: Throwable) {
                browserTabsTracker.applyFetchFailure(token, err)
                if (!browserTabsTracker.isSupported) {
                    _state.update { it.copy(browserTabsBySession = emptyMap()) }
                }
            }
        }
    }

    /** Cached lookup of a GitHub PR or Issue URL via `git.issue`, avoiding repeated RPCs while editing. */
    suspend fun lookupGitHubIssue(url: String): IssueLookup? {
        val key = url.trim().lowercase()
        synchronized(gitHubIssueCache) {
            gitHubIssueCache[key]?.let { return it }
        }
        if (!isOnline) return null
        val fetched = runCatching { client.issue(url) }.getOrNull() ?: return null
        synchronized(gitHubIssueCache) {
            if (gitHubIssueCache.size >= 120) {
                val oldest = gitHubIssueCache.keys.firstOrNull()
                if (oldest != null) gitHubIssueCache.remove(oldest)
            }
            gitHubIssueCache[key] = fetched
        }
        return fetched
    }

    /** 并发读取 `host.info` 与 `updates.status`，并对跨断连重启会话执行版本升级和解。 */
    suspend fun refreshUpdateAdminState() {
        val (details, settings) = coroutineScope {
            val detailsDeferred = async { runCatching { client.hostDetails() }.getOrNull() }
            val settingsDeferred = async { runCatching { client.hostSettings() }.getOrNull() }
            detailsDeferred.await() to settingsDeferred.await()
        }
        if (details != null) {
            _state.update { cur ->
                cur.copy(
                    hostDetails = details,
                    version = details.version.takeIf { it.isNotBlank() } ?: cur.version,
                )
            }
        }
        if (settings != null) {
            applyHostSettings(settings)
        }
        runCatching { refreshPluginRefs() }
        runCatching { refreshKettuCommands() }
        val supportsUpdates = details?.updates ?: _state.value.hostDetails?.updates ?: true
        val latest = if (supportsUpdates) {
            runCatching { client.updateStatus() }.getOrNull()
        } else {
            null
        }
        val detailsVersion = details?.version?.takeIf { it.isNotBlank() } ?: _state.value.version
        updateTrackerState { tracker ->
            tracker.reconciledAfterReconnect(
                detailsVersion = detailsVersion,
                status = latest,
                nowMs = nowMs(),
            )
        }
        if (latest != null) {
            onUpdateStatusChanged?.invoke(latest)
        }
    }

    /** 主动拉取一次主机更新状态并应用到状态机。 */
    suspend fun refreshUpdateStatus(): Result<HostUpdateStatus?> {
        if (!isOnline) return Result.success(_state.value.updateStatus)
        val details = runCatching { client.hostDetails() }.getOrNull()
        if (details != null) {
            _state.update { cur ->
                cur.copy(
                    hostDetails = details,
                    version = details.version.takeIf { it.isNotBlank() } ?: cur.version,
                )
            }
            if (!details.updates) {
                updateTrackerState { it.reconciledAfterReconnect(details.version, null, nowMs()) }
                return Result.success(null)
            }
        }
        return runCatching {
            val status = client.updateStatus()
            applyUpdateStatus(status)
            status
        }
    }

    /** 主动检查 Kettu 新版本并同步最新状态。 */
    suspend fun checkForUpdate(): Result<HostUpdateStatus> {
        updateTrackerState { it.dismissCompletedUpdate() }
        return runCatching {
            val status = client.checkForUpdate()
            applyUpdateStatus(status)
            status
        }
    }

    /** 触发下载更新，点击瞬间进入提交态，并在 RPC 返回时应用同步状态（兼容旧主机返回 null）。 */
    suspend fun downloadUpdate(): Result<HostUpdateStatus?> {
        updateTrackerState { it.beginAction(HostUpdateTracker.PendingAction.Downloading) }
        return try {
            val returned = client.downloadUpdate()
            updateTrackerState { it.finishAction(returnedStatus = returned, nowMs = nowMs()) }
            Result.success(returned)
        } catch (e: CancellationException) {
            updateTrackerState { it.failAction() }
            throw e
        } catch (e: Throwable) {
            updateTrackerState { it.failAction() }
            Result.failure(e)
        }
    }

    /** 触发重启以安装已就绪更新；若主机在应答前退出安装，自动进入重启重连等待而非报错。 */
    suspend fun restartToUpdate(): Result<HostUpdateStatus?> {
        val expectLegacyRestart = !_state.value.supportsRemoteUpdateFlow
        updateTrackerState { it.beginAction(HostUpdateTracker.PendingAction.Restarting) }
        return try {
            val returned = client.restartToUpdate()
            updateTrackerState {
                it.finishAction(
                    returnedStatus = returned,
                    expectedRestart = expectLegacyRestart,
                    nowMs = nowMs(),
                )
            }
            Result.success(returned)
        } catch (e: CancellationException) {
            updateTrackerState { it.failAction() }
            throw e
        } catch (e: HostRpcException) {
            if (isExpectedRestartDisconnect(e)) {
                val now = nowMs()
                updateTrackerState {
                    it.finishAction(returnedStatus = null, expectedRestart = true, nowMs = now)
                        .connectionChanged(connected = false, nowMs = now)
                }
                Result.success(null)
            } else {
                updateTrackerState { it.failAction() }
                Result.failure(e)
            }
        } catch (e: Throwable) {
            updateTrackerState { it.failAction() }
            Result.failure(e)
        }
    }

    /** 响应主机更新时机确认（立即重启 / 空闲后重启 / 取消），并发冲突时自动拉取最新状态对齐。 */
    suspend fun confirmUpdate(
        requestId: String,
        action: UpdateConfirmationAction,
    ): Result<HostUpdateStatus?> {
        updateTrackerState { it.beginAction(HostUpdateTracker.PendingAction.Confirming(action)) }
        return try {
            val returned = client.confirmUpdate(requestId, action)
            updateTrackerState {
                it.finishAction(
                    returnedStatus = returned,
                    expectedRestart = action == UpdateConfirmationAction.NOW,
                    nowMs = nowMs(),
                )
            }
            Result.success(returned)
        } catch (e: CancellationException) {
            updateTrackerState { it.failAction() }
            throw e
        } catch (e: HostRpcException) {
            when {
                e.code == "conflict" -> {
                    // 另一端（如桌面弹窗）刚先回答了同一条确认请求：静默拉取最新状态以解除旧卡片。
                    updateTrackerState { it.failAction() }
                    val latest = runCatching { client.updateStatus() }.getOrNull()
                    if (latest != null) applyUpdateStatus(latest)
                    Result.success(latest)
                }
                action == UpdateConfirmationAction.NOW && isExpectedRestartDisconnect(e) -> {
                    val now = nowMs()
                    updateTrackerState {
                        it.finishAction(returnedStatus = null, expectedRestart = true, nowMs = now)
                            .connectionChanged(connected = false, nowMs = now)
                    }
                    Result.success(null)
                }
                else -> {
                    updateTrackerState { it.failAction() }
                    Result.failure(e)
                }
            }
        } catch (e: Throwable) {
            updateTrackerState { it.failAction() }
            Result.failure(e)
        }
    }

    /** 取消正在进行的下载、待确认请求或空闲等待重启，并同步返回的最新状态。 */
    suspend fun cancelUpdate(): Result<HostUpdateStatus?> {
        updateTrackerState { it.beginAction(HostUpdateTracker.PendingAction.Cancelling) }
        return try {
            val returned = client.cancelUpdate()
            updateTrackerState { it.finishAction(returnedStatus = returned, nowMs = nowMs()) }
            Result.success(returned)
        } catch (e: CancellationException) {
            updateTrackerState { it.failAction() }
            throw e
        } catch (e: Throwable) {
            updateTrackerState { it.failAction() }
            Result.failure(e)
        }
    }

    /** 推迟当前版本的更新提醒。 */
    suspend fun dismissUpdate(): Result<Unit> = runCatching {
        client.dismissUpdate()
        refreshUpdateStatus()
        Unit
    }

    /** 关闭升级成功后的一次性完成提示横幅。 */
    fun dismissCompletedUpdate() {
        updateTrackerState { it.dismissCompletedUpdate() }
    }

    private fun applyUpdateStatus(status: HostUpdateStatus) {
        updateTrackerState { it.apply(status = status, nowMs = nowMs()) }
        onUpdateStatusChanged?.invoke(status)
    }

    private fun updateTrackerState(transform: (HostUpdateTracker) -> HostUpdateTracker) {
        _state.update { cur ->
            val nextTracker = transform(cur.updateTracker)
            val status = nextTracker.status
            val readyVer = when (val st = status?.state) {
                is HostUpdateStatus.State.Ready -> st.version.takeIf { it.isNotEmpty() && status.dismissed != it }
                else -> null
            }
            val nextVersion = status?.current?.takeIf { it.isNotBlank() } ?: cur.version
            cur.copy(
                updateTracker = nextTracker,
                updateReadyVersion = readyVer,
                version = nextVersion,
            )
        }
    }

    internal fun botAvatarVersion(botId: String): Int = _botAvatarVersions.value[botId] ?: 0

    private fun botAvatarCacheKey(botId: String, file: String): String = "$botId:$file"

    private fun markFixedBotAvatarsStale() {
        for (key in botAvatarCache.keys) {
            val sep = key.indexOf(':')
            if (sep <= 0) continue
            val file = key.substring(sep + 1)
            if (!BotAvatar.isNamedByContent(file)) {
                staleBotAvatars.add(key)
            }
        }
    }

    private fun invalidateBotAvatarCache(botId: String, keeping: BotAvatar? = null) {
        val prefix = "$botId:"
        val files = keeping?.assetFiles.orEmpty()
        val keptKeys = files.mapTo(HashSet(files.size)) { botAvatarCacheKey(botId, it) }
        botAvatarCache.keys.removeAll { it.startsWith(prefix) && it !in keptKeys }
        staleBotAvatars.removeAll { it.startsWith(prefix) }
        for (file in files) {
            if (!BotAvatar.isNamedByContent(file)) {
                staleBotAvatars.add(botAvatarCacheKey(botId, file))
            }
        }
        botAvatarGenerations.merge(botId, 1, Int::plus)
        _botAvatarVersions.update { cur -> cur + (botId to ((cur[botId] ?: 0) + 1)) }
        deviceCache?.removeAvatars(botId, id, except = files)
    }

    private fun invalidateBotAvatarIfChanged(previous: BotView?, incoming: BotView) {
        if (previous == null) return
        val changed = previous.avatar != incoming.avatar
        // A file not named by its content may hold another picture whenever the Bot changes.
        val mayHaveChanged = previous.updatedAt != incoming.updatedAt &&
            incoming.avatar.assetFiles.any { !BotAvatar.isNamedByContent(it) }
        if (changed || mayHaveChanged) {
            invalidateBotAvatarCache(incoming.id, keeping = incoming.avatar)
        }
    }

    private fun invalidateBotAvatarForEvent(event: HostEventMessage) {
        when (event) {
            is HostEventMessage.BotChanged ->
                invalidateBotAvatarIfChanged(hostCache.bots[event.bot.id], event.bot)
            is HostEventMessage.BotRemoved ->
                invalidateBotAvatarCache(event.botId)
            else -> Unit
        }
    }

    private fun invalidateChangedBotAvatars(incoming: BotList) {
        val previous = hostCache.bots
        val incomingIds = HashSet<String>(incoming.bots.size)
        for (bot in incoming.bots) {
            incomingIds.add(bot.id)
            invalidateBotAvatarIfChanged(previous[bot.id], bot)
        }
        for (previousId in previous.keys) {
            if (previousId !in incomingIds) {
                invalidateBotAvatarCache(previousId)
            }
        }
    }

    private fun clearAllBotAvatars() {
        val botIds = HashSet<String>()
        for (key in botAvatarCache.keys) {
            val sep = key.indexOf(':')
            if (sep > 0) botIds.add(key.substring(0, sep))
        }
        botAvatarCache.clear()
        staleBotAvatars.clear()
        for (botId in botIds) {
            botAvatarGenerations.merge(botId, 1, Int::plus)
        }
        if (botIds.isNotEmpty()) {
            _botAvatarVersions.update { cur -> cur + botIds.associateWith { (cur[it] ?: 0) + 1 } }
        }
    }

    /**
     * The Bot's picture this device has now, for the first frame that shows it: the one in memory,
     * else its copy on disk. Corrupt or mismatched files are ignored so startup continues normally.
     */
    fun cachedBotAvatarDataUrl(botId: String, file: String): String? {
        if (file.isBlank()) return null
        val key = botAvatarCacheKey(botId, file)
        botAvatarCache[key]?.let { return it }
        val stored = deviceCache?.avatar(file, botId, id) ?: return null
        val dataUrl = runCatching { stored.toString(Charsets.UTF_8) }.getOrNull() ?: return null
        val rawBytes = BotAvatar.decodeDataUrlBytes(dataUrl) ?: return null
        if (!BotAvatar.isContent(rawBytes, file)) return null
        botAvatarCache[key] = dataUrl
        if (!BotAvatar.isNamedByContent(file)) {
            staleBotAvatars.add(key)
        }
        return dataUrl
    }

    /**
     * Reads a Bot's uploaded or pack avatar image via `bots.readAvatar` unless the copy kept here
     * is known to match, and saves it for future launches. Returns null while the computer is
     * offline; content-named files are only kept when the payload SHA-256 matches the name.
     */
    suspend fun loadBotAvatarDataUrl(botId: String, file: String): String? {
        if (file.isBlank()) return null
        val key = botAvatarCacheKey(botId, file)
        val cached = cachedBotAvatarDataUrl(botId, file)
        if (cached != null && key !in staleBotAvatars) return cached
        if (!isOnline) return null
        // The same Bot is often on screen several times: the others wait for the first read.
        return botAvatarReads.getOrPut(key) { Mutex() }.withLock {
            val afterLock = cachedBotAvatarDataUrl(botId, file)
            if (afterLock != null && key !in staleBotAvatars) return@withLock afterLock
            if (!isOnline) return@withLock null
            val generation = botAvatarGenerations[botId] ?: 0
            val url = try {
                client.readBotAvatar(botId)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }?.takeIf { it.isNotBlank() } ?: return@withLock null
            if ((botAvatarGenerations[botId] ?: 0) != generation) return@withLock null
            val rawBytes = BotAvatar.decodeDataUrlBytes(url) ?: return@withLock null
            // Another picture than the name's still shows, but is not kept under it.
            if (BotAvatar.isContent(rawBytes, file)) {
                botAvatarCache[key] = url
                staleBotAvatars.remove(key)
                deviceCache?.saveAvatar(url.toByteArray(Charsets.UTF_8), file, botId, id)
            }
            url
        }
    }

    /** Refreshes cached agent configuration options from the host when online. */
    suspend fun refreshAgentOptions(): Result<List<AgentOptions>> =
        runCatching {
            val options = client.agentOptions()
            hostCache.loadAgentOptions(options)
            publishCache()
            persistLists()
            options
        }

    /** Creates a new Bot on this host and updates cached state immediately. */
    suspend fun createBot(draft: BotDraft): Result<BotView> =
        runCatching {
            val created = client.createBot(draft)
            hostCache.apply(HostEventMessage.BotChanged(created))
            publishCache()
            persistLists()
            created
        }

    /** Updates an existing Bot on this host and updates cached state immediately. */
    suspend fun updateBot(botId: String, changes: BotChanges): Result<BotView> =
        runCatching {
            val updated = client.updateBot(botId, changes)
            if (changes.avatar != null) {
                invalidateBotAvatarCache(botId, keeping = updated.avatar)
            } else {
                invalidateBotAvatarIfChanged(hostCache.bots[botId], updated)
            }
            hostCache.apply(HostEventMessage.BotChanged(updated))
            publishCache()
            persistLists()
            updated
        }

    /** Deletes a Bot on this host, removes it from cache immediately, and refreshes sessions. */
    suspend fun deleteBot(botId: String, keepSessions: Boolean = true): Result<Unit> =
        runCatchingActive {
            client.deleteBot(botId, keepSessions = keepSessions)
            _state.value.bots.firstOrNull { it.id == botId }?.allChats?.forEach { forgetBotComposer(botId, it.id) }
            invalidateBotAvatarCache(botId)
            hostCache.apply(HostEventMessage.BotRemoved(botId))
            publishCache()
            persistLists()
            scheduleRefresh()
        }

    /** Refreshes available local and paired computer project targets (`bots.listTargets`). */
    suspend fun refreshBotTargets(botId: String? = null): Result<List<BotHostTarget>> =
        runCatching {
            val targets = client.botTargets(botId)
            if (botId.isNullOrBlank()) {
                _state.update { it.copy(botTargets = targets) }
            }
            targets
        }

    /** Sends a prompt (and optional attachment content blocks / start overrides) to a Bot's isolated main conversation. */
    suspend fun sendBotMain(
        botId: String,
        text: String,
        content: List<UserContent>? = null,
        start: BotChatStart? = null,
    ): Result<BotSendMainResult> =
        runCatching {
            val result = client.sendBotMain(botId = botId, text = text, content = content, start = start)
            hostCache.apply(HostEventMessage.BotChanged(result.bot))
            publishCache()
            persistLists()
            result
        }

    /** Hands off a prompt from a regular session to a Bot (`bots.handoff`). */
    suspend fun handoffToBot(
        botId: String,
        sessionId: String,
        text: String,
        contextSummary: String? = null,
        requestId: String? = null,
    ): Result<BotHandoffResult> =
        runCatching {
            client.handoffToBot(
                botId = botId,
                sessionId = sessionId,
                text = text,
                contextSummary = contextSummary,
                requestId = requestId,
            )
        }.onFailure { err ->
            if (err is CancellationException) throw err
        }

    /** Pauses or resumes a Bot on this host and updates cached state immediately. */
    fun setBotPaused(botId: String, paused: Boolean) {
        scope.launch {
            runCatching {
                val updated = client.setBotPaused(botId, paused)
                hostCache.apply(HostEventMessage.BotChanged(updated))
                publishCache()
                persistLists()
            }.onFailure { reportActionError(it.message) }
        }
    }

    /** Detaches a Bot work session into a regular user project session (D9). */
    fun detachBotSession(sessionId: String, onSuccess: (() -> Unit)? = null) {
        scope.launch {
            runCatching {
                client.detachBotSession(sessionId)
                refreshAll()
                onSuccess?.invoke()
            }.onFailure { reportActionError(it.message) }
        }
    }

    /** Retries an offline pending or failed Bot dispatch request. */
    fun retryPendingBotRequest(requestId: String) {
        scope.launch {
            runCatching {
                val updated = client.retryPendingBotRequest(requestId)
                hostCache.apply(HostEventMessage.BotRequestUpdated(updated))
                publishCache()
                persistLists()
            }.onFailure { reportActionError(it.message) }
        }
    }

    /** Cancels an active or pending Bot dispatch request. */
    fun cancelBotRequest(requestId: String) {
        scope.launch {
            runCatching {
                val updated = client.cancelBotRequest(requestId)
                hostCache.apply(HostEventMessage.BotRequestUpdated(updated))
                publishCache()
                persistLists()
            }.onFailure { reportActionError(it.message) }
        }
    }

    /** Archives all completed Bot dispatch requests for a Bot. */
    fun archiveDoneBotRequests(botId: String, onDone: ((Int) -> Unit)? = null) {
        scope.launch {
            runCatching {
                val archived = client.archiveDoneBotRequests(botId)
                refreshAll()
                onDone?.invoke(archived)
            }.onFailure { reportActionError(it.message) }
        }
    }

    /** Refreshes the list of installed plugin Bot channels from the host. */
    suspend fun refreshBotChannels(): Result<List<BotChannelView>> =
        runCatching {
            val channels = client.botChannelsList()
            hostCache.apply(HostEventMessage.BotChannelsChanged(channels))
            publishCache()
            persistLists()
            channels
        }

    /** Updates host-level shared config for an installed plugin Bot channel. */
    suspend fun configureBotChannel(
        channelKey: String,
        enabled: Boolean? = null,
        defaultBotId: String? = null,
        clearDefaultBotId: Boolean = false,
        ownerIds: List<String>? = null,
        allowGroupMention: Boolean? = null,
        allowedChatIds: List<String>? = null,
    ): Result<BotChannelView> =
        runCatching {
            val updated = client.configureBotChannel(
                channelKey = channelKey,
                enabled = enabled,
                defaultBotId = defaultBotId,
                clearDefaultBotId = clearDefaultBotId,
                ownerIds = ownerIds,
                allowGroupMention = allowGroupMention,
                allowedChatIds = allowedChatIds,
            )
            hostCache.upsertBotChannel(updated)
            publishCache()
            persistLists()
            updated
        }

    /** Updates a single Bot's binding (`enabled`, `replyMode`, `scope`) for a plugin channel. */
    suspend fun bindBotChannel(
        botId: String,
        channelKey: String,
        binding: BotChannelBinding,
    ): Result<BotView> =
        runCatching {
            val updated = client.bindBotChannel(botId, channelKey, binding)
            hostCache.apply(HostEventMessage.BotChanged(updated))
            publishCache()
            persistLists()
            updated
        }

    /** Runs the plugin's `botChannel.test` hook to validate configured credentials. */
    suspend fun testBotChannel(
        channelKey: String,
        botId: String? = null,
    ): Result<BotChannelTestResult> =
        runCatching { client.testBotChannel(channelKey, botId = botId) }

    /** Generates a 6-digit `/pair <code>` token (pass [botId] for 1:1 external channels). */
    suspend fun startBotChannelPairing(
        channelKey: String,
        botId: String? = null,
    ): Result<BotPairingCode> =
        runCatching {
            val code = client.startBotChannelPairing(channelKey, botId = botId)
            if (botId == null) {
                val existing = hostCache.botChannels.firstOrNull { it.channelKey == channelKey }
                if (existing != null) {
                    hostCache.upsertBotChannel(existing.copy(pairingCode = code))
                    publishCache()
                    persistLists()
                }
            } else {
                runCatching { refreshBotChannels() }
            }
            code
        }

    // ------------------------------------------------------------------------
    // Bots v2 visibility, multi-chat, delivery, space, channels, webhooks, SSH
    // ------------------------------------------------------------------------

    /** Registers a foreground Bot screen claim and optimistically clears unread when online. */
    fun botAppear(screen: java.util.UUID, botId: String, chatSessionId: String? = null) {
        botScreens.appear(screen, botId = botId, chatSessionId = chatSessionId)
        app?.onBotChatSeen(this, botId, chatSessionId)
        if (isOnline && hostCache.clearBotUnread(botId)) {
            publishCache()
            persistLists()
        }
    }

    /** Releases a foreground Bot screen claim. */
    fun botDisappear(screen: java.util.UUID) {
        botScreens.disappear(screen)
    }

    private fun clearUnreadForVisibleBots() {
        var changed = false
        for (botId in botScreens.shownBotIds) {
            if (hostCache.clearBotUnread(botId)) changed = true
        }
        if (changed) {
            publishCache()
            persistLists()
        }
    }

    /** Refreshes the full Bot list, requests, and installed channel plugins (`bots.list`). */
    suspend fun refreshBots(): Result<BotList> = runCatching {
        val list = client.bots()
        invalidateChangedBotAvatars(list)
        hostCache.loadBots(list)
        if (isOnline) {
            for (botId in botScreens.shownBotIds) {
                hostCache.clearBotUnread(botId)
            }
        }
        publishCache()
        persistLists()
        list
    }

    /** Refreshes a single Bot snapshot (`bots.get`). */
    suspend fun refreshBot(botId: String): Result<BotView> = runCatching {
        val fresh = client.bot(botId)
        val shown = if (isOnline && fresh.unread && botScreens.isShowing(botId)) {
            fresh.copy(unread = false)
        } else {
            fresh
        }
        invalidateBotAvatarIfChanged(hostCache.bots[botId], shown)
        hostCache.apply(HostEventMessage.BotChanged(shown))
        publishCache()
        persistLists()
        shown
    }

    /** Refreshes the safe read-only managed SSH server list (`sshVault.get`). */
    suspend fun refreshSshServers(): Result<List<ManagedSshServer>> = runCatching {
        val servers = client.sshVault().activeServers
        _state.update { it.copy(sshServers = servers) }
        servers
    }

    /** 拉取主机当前活跃的托管 SSH 访问租约（`ssh.listLeases`），按需合并到本地状态。 */
    suspend fun refreshSshLeases(sessionId: String? = null): Result<List<SshAccessLease>> = runCatching {
        val leases = client.listSshLeases(sessionId = sessionId)
        _state.update { cur ->
            val merged = if (sessionId == null) {
                leases
            } else {
                cur.sshLeases.filterNot { it.sessionId == sessionId } + leases
            }
            cur.copy(sshLeases = merged)
        }
        leases
    }

    /** 撤销单条或全部托管 SSH 访问租约（`ssh.revokeLease`），并乐观更新本地活跃集合。 */
    suspend fun revokeSshLease(leaseId: String? = null, all: Boolean? = null): Result<Int> = runCatching {
        val revoked = client.revokeSshLease(leaseId = leaseId, all = all)
        _state.update { cur ->
            val next = when {
                all == true -> emptyList()
                leaseId != null -> cur.sshLeases.filterNot { it.id == leaseId }
                else -> cur.sshLeases
            }
            cur.copy(sshLeases = next)
        }
        revoked
    }

    /** Exports a Bot `.zip` archive (`bots.export`). */
    suspend fun exportBot(botId: String): Result<BotExportResult> =
        runCatching { client.exportBot(botId) }

    /** Moves an idle Bot to another paired computer (`bots.moveHome`). */
    suspend fun moveBotHome(botId: String, hostId: String): Result<Unit> = runCatching {
        client.moveBotHome(botId, hostId)
        invalidateBotAvatarCache(botId)
        hostCache.apply(HostEventMessage.BotRemoved(botId))
        publishCache()
        persistLists()
    }

    /** Dismisses idle cleanup prompts for a batch of Bots (`bots.dismissIdle`). */
    suspend fun dismissIdleBots(botIds: List<String>): Result<Int> = runCatching {
        val dismissed = client.dismissIdleBots(botIds)
        refreshBots()
        dismissed
    }

    /** Resets a Bot's main conversation thread (`bots.resetMain`). */
    suspend fun resetBotMain(botId: String): Result<BotView> = runCatching {
        val updated = client.resetBotMain(botId)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Uploads a custom avatar image for a Bot (`bots.uploadAvatar`). */
    suspend fun uploadBotAvatar(
        botId: String,
        mimeType: String,
        dataBase64: String,
        crop: BotAvatar.Crop? = null,
    ): Result<BotView> = runCatching {
        val updated = client.uploadBotAvatar(botId, mimeType, dataBase64, crop)
        invalidateBotAvatarCache(botId, keeping = updated.avatar)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Validates a local or remote non-project folder path (`bots.checkFolder`). */
    suspend fun checkBotFolder(hostId: String?, path: String): Result<BotCheckFolderResult> =
        runCatching { client.checkBotFolder(hostId, path) }

    /** Opens a new parallel user conversation on a Bot (`bots.newChat`). */
    suspend fun newBotChat(botId: String): Result<BotNewChatResult> = runCatching {
        val result = client.newBotChat(botId)
        hostCache.apply(HostEventMessage.BotChanged(result.bot))
        publishCache()
        persistLists()
        result
    }

    /** Sends a message to a specific Bot conversation (`bots.sendChat`). */
    suspend fun sendBotChat(
        botId: String,
        chatId: String,
        text: String,
        content: List<UserContent>? = null,
        start: BotChatStart? = null,
        requestId: String? = null,
    ): Result<BotSendMainResult> = runCatching {
        val result = client.sendBotChat(botId, chatId, text, content, start, requestId)
        hostCache.apply(HostEventMessage.BotChanged(result.bot))
        publishCache()
        persistLists()
        result
    }

    /** Archives a Bot conversation (`bots.archiveChat`). */
    suspend fun archiveBotChat(botId: String, chatId: String): Result<BotView> = runCatchingActive {
        val updated = client.archiveBotChat(botId, chatId)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Restores an archived Bot conversation (`bots.restoreChat`). */
    suspend fun restoreBotChat(botId: String, chatId: String): Result<BotView> = runCatchingActive {
        val updated = client.restoreBotChat(botId, chatId)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Permanently deletes a Bot conversation (`bots.deleteChat`). */
    suspend fun deleteBotChat(botId: String, chatId: String): Result<BotView> = runCatchingActive {
        val updated = client.deleteBotChat(botId, chatId)
        forgetBotComposer(botId, chatId)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Renames a Bot conversation (`bots.renameChat`). */
    suspend fun renameBotChat(botId: String, chatId: String, title: String): Result<BotView> = runCatchingActive {
        val updated = client.renameBotChat(botId, chatId, title)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Sets a personal Bot conversation as the Bot's default chat (`bots.setDefaultChat`). */
    suspend fun setBotDefaultChat(botId: String, chatId: String): Result<BotView> = runCatchingActive {
        val updated = client.setBotDefaultChat(botId, chatId)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Sets a per-chat permission level override (`bots.setChatLevel`). */
    suspend fun setBotChatLevel(
        botId: String,
        chatId: String,
        level: BotGrantLevel,
    ): Result<BotView> = runCatching {
        val updated = client.setBotChatLevel(botId, chatId, level)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Dispatches a new Bot work session (`bots.dispatch`). */
    suspend fun dispatchBot(params: BotDispatchParams): Result<BotRequest> = runCatching {
        val created = client.dispatchBot(params)
        hostCache.apply(HostEventMessage.BotRequestUpdated(created))
        publishCache()
        persistLists()
        created
    }

    /**
     * Runs a code delivery action on a Bot request (`bots.deliveryAction`). [inspected] is what the
     * user was shown before a discard, only when that loses work.
     */
    suspend fun botDeliveryAction(
        requestId: String,
        action: BotDeliveryAction,
        inspected: WorktreeInspection? = null,
    ): Result<BotRequest> = answers.givenHere(requestId) {
        runCatching {
            val updated = client.botDeliveryAction(requestId, action, inspected)
            hostCache.apply(HostEventMessage.BotRequestUpdated(updated))
            publishCache()
            persistLists()
            updated
        }
    }

    /**
     * Ends the terminals open in a folder and those of the [sessions] working in it, as the desktop
     * does before it removes the folder.
     */
    internal suspend fun endTerminals(path: String, sessions: Set<String> = emptySet()) {
        if (!_state.value.terminalAllowed || path.isEmpty()) return
        val open = runCatching { terminals.list() }.getOrDefault(emptyList())
        for (terminal in open) {
            if (terminal.exitCode != null) continue
            if (terminal.projectPath == path || terminal.sessionId in sessions) runCatching { terminals.kill(terminal.id) }
        }
    }

    /** These sessions and their sub-sessions at any depth. */
    internal fun sessionsWorkingFor(ids: List<String>): Set<String> {
        val users = ids.toMutableSet()
        val all = _state.value.sessions
        while (all.any { it.parentId in users && users.add(it.id) }) Unit
        return users
    }

    /** Reassigns an offline-waiting Bot request to another computer (`bots.moveRequest`). */
    suspend fun moveBotRequest(requestId: String, hostId: String?): Result<BotRequest> = runCatching {
        val updated = client.moveBotRequest(requestId, hostId)
        hostCache.apply(HostEventMessage.BotRequestUpdated(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Moves a queued Bot request to the front of its queue (`bots.moveToFront`). */
    suspend fun moveBotRequestToFront(requestId: String): Result<BotRequest> = runCatching {
        val updated = client.moveBotRequestToFront(requestId)
        hostCache.apply(HostEventMessage.BotRequestUpdated(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Dismisses specific finished or timed-out Bot requests from the Tasks list (`bots.archiveRequests`). */
    suspend fun archiveBotRequests(requestIds: List<String>): Result<List<BotRequest>> = runCatching {
        val updated = client.archiveBotRequests(requestIds)
        for (req in updated) hostCache.apply(HostEventMessage.BotRequestUpdated(req))
        if (updated.isNotEmpty()) {
            publishCache()
            persistLists()
        }
        updated
    }

    /** Restores previously dismissed Bot requests back to the Tasks list (`bots.unarchiveRequests`). */
    suspend fun unarchiveBotRequests(requestIds: List<String>): Result<List<BotRequest>> = runCatching {
        val updated = client.unarchiveBotRequests(requestIds)
        for (req in updated) hostCache.apply(HostEventMessage.BotRequestUpdated(req))
        if (updated.isNotEmpty()) {
            publishCache()
            persistLists()
        }
        updated
    }

    /** Copies a Bot work session into a regular user project session (`bots.copyAsMySession`). */
    suspend fun copyBotWorkAsMySession(sessionId: String): Result<BotCopiedSessionResult> = runCatching {
        val copied = client.copyBotWorkAsMySession(sessionId)
        if (copied.hostId == null || copied.hostId == id) {
            hostCache.apply(HostEventMessage.SessionSummaryUpdated(copied.session))
            publishCache()
            persistLists()
        }
        copied
    }

    /** Lists files across a Bot's three space partitions (`bots.spaceList`). */
    suspend fun botSpaceList(botId: String): Result<BotSpaceList> =
        runCatching { client.botSpaceList(botId) }

    /** Uploads a file into a Bot's `inbox` space partition (`bots.spaceAdd`). */
    suspend fun botSpaceAdd(botId: String, name: String, bytes: ByteArray): Result<BotWorkspaceEntry> =
        runCatching { client.botSpaceAdd(botId, name, bytes) }

    /** Lists entries in a Bot's workspace directory (`bots.workspaceList`). */
    suspend fun botWorkspaceList(botId: String, path: String? = null): Result<BotWorkspaceList> =
        runCatching { client.botWorkspaceList(botId, path) }

    /** Reads a file preview from a Bot's workspace (`bots.workspaceRead`). */
    suspend fun botWorkspaceRead(botId: String, path: String): Result<BotWorkspaceFileContent> =
        runCatching { client.botWorkspaceRead(botId, path) }

    /** Cleans temporary files or a subpath in a Bot's workspace (`bots.workspaceClean`). */
    suspend fun botWorkspaceClean(botId: String, path: String? = null): Result<Int> =
        runCatching { client.botWorkspaceClean(botId, path) }

    /** Reveals a Bot's space or file in the host desktop file manager (`bots.workspaceReveal`). */
    suspend fun botWorkspaceReveal(botId: String, path: String? = null): Result<Boolean> =
        runCatching { client.botWorkspaceReveal(botId, path) }

    /** Refreshes pending external-channel Bot memory proposals (`bots.memoryProposals`). */
    suspend fun refreshBotMemoryProposals(botId: String): Result<List<BotMemoryProposal>> = runCatching {
        val proposals = client.botMemoryProposals(botId)
        hostCache.loadBotMemoryProposals(botId, proposals)
        publishCache()
        proposals
    }

    /** Accepts or skips an external Bot memory proposal (`bots.answerMemoryProposal`). */
    suspend fun answerBotMemoryProposal(
        botId: String,
        sessionId: String,
        entryId: String,
        remember: Boolean,
    ): Result<Unit> = runCatching {
        client.answerBotMemoryProposal(botId, sessionId, entryId, remember)
        val remaining = hostCache.botMemoryProposals[botId].orEmpty()
            .filterNot { it.sessionId == sessionId && it.entryId == entryId }
        hostCache.loadBotMemoryProposals(botId, remaining)
        publishCache()
    }

    /** Updates host-level shared config for a plugin Bot channel using a [BotChannelConfigPatch]. */
    suspend fun configureBotChannel(
        channelKey: String,
        config: BotChannelConfigPatch,
    ): Result<BotChannelView> = runCatching {
        val updated = client.configureBotChannel(channelKey, config)
        hostCache.upsertBotChannel(updated)
        publishCache()
        persistLists()
        updated
    }

    /** Applies a partial binding patch for a Bot on an external channel (`bots.channelBind`). */
    suspend fun bindBotChannel(
        botId: String,
        channelKey: String,
        binding: BotChannelBindingPatch,
    ): Result<BotView> = runCatching {
        val updated = client.bindBotChannel(botId, channelKey, binding)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Connects a Bot's 1:1 external channel credentials (`bots.channelConnect`). */
    suspend fun connectBotChannel(
        botId: String,
        channelKey: String,
        credentials: Map<String, String>,
    ): Result<BotView> = runCatching {
        val updated = client.connectBotChannel(botId, channelKey, credentials)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        runCatching { refreshBotChannels() }
        updated
    }

    /** Disconnects a Bot's 1:1 external channel connection (`bots.channelDisconnect`). */
    suspend fun disconnectBotChannel(botId: String, channelKey: String): Result<BotView> = runCatching {
        val updated = client.disconnectBotChannel(botId, channelKey)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        runCatching { refreshBotChannels() }
        updated
    }

    /** Unbinds a paired owner identity on a Bot's external channel (`bots.channelOwnerUnbind`). */
    suspend fun unbindBotChannelOwner(
        botId: String,
        channelKey: String,
        ownerId: String,
    ): Result<Unit> = runCatching {
        client.unbindBotChannelOwner(botId, channelKey, ownerId)
        runCatching { refreshBotChannels() }
    }

    /** Approves or declines a group join request on a 1:1 channel (`bots.channelGroupAnswer`). */
    suspend fun answerBotChannelGroup(
        botId: String,
        channelKey: String,
        chatId: String,
        join: Boolean,
    ): Result<Unit> = runCatching {
        client.answerBotChannelGroup(botId, channelKey, chatId, join)
        runCatching { refreshBotChannels() }
    }

    /** Removes a joined group from a 1:1 channel (`bots.channelGroupRemove`). */
    suspend fun removeBotChannelGroup(
        botId: String,
        channelKey: String,
        chatId: String,
    ): Result<Unit> = runCatching {
        client.removeBotChannelGroup(botId, channelKey, chatId)
        runCatching { refreshBotChannels() }
    }

    /** Sends or keeps internal a queued external group reply (`bots.channelReplyAnswer`). */
    suspend fun answerBotChannelReply(
        botId: String,
        replyId: String,
        sendToChannel: Boolean,
        text: String? = null,
    ): Result<BotView> = answers.givenHere(replyId) {
        runCatching {
            val updated = client.answerBotChannelReply(botId, replyId, sendToChannel, text)
            hostCache.apply(HostEventMessage.BotChanged(updated))
            publishCache()
            persistLists()
            updated
        }
    }

    /** Answers an in-session Bot target access card (`sessions.answerBotTargetAccess`). */
    suspend fun answerBotTargetAccess(
        sessionId: String,
        entryId: String,
        decision: BotTargetAccessDecision,
        projectMode: BotHostProjectMode? = null,
        projectPaths: List<String>? = null,
        level: BotGrantLevel? = null,
        registerProject: Boolean? = null,
    ): Result<Unit> = answers.givenHere(entryId) {
        runCatching {
            client.answerBotTargetAccess(
                sessionId = sessionId,
                entryId = entryId,
                decision = decision,
                projectMode = projectMode,
                projectPaths = projectPaths,
                level = level,
                registerProject = registerProject,
            )
        }
    }

    /** Creates a Bot webhook and returns its one-time signing secret (`bots.webhookCreate`). */
    suspend fun createBotWebhook(
        botId: String,
        webhook: BotWebhookInput,
    ): Result<BotWebhookSecretResult> = runCatching {
        val result = client.createBotWebhook(botId, webhook)
        hostCache.apply(HostEventMessage.BotChanged(result.bot))
        publishCache()
        persistLists()
        result
    }

    /** Updates a Bot webhook configuration (`bots.webhookUpdate`). */
    suspend fun updateBotWebhook(
        botId: String,
        webhookId: String,
        changes: BotWebhookInput,
    ): Result<BotView> = runCatching {
        val updated = client.updateBotWebhook(botId, webhookId, changes)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Rotates a Bot webhook signing secret (`bots.webhookRotate`). */
    suspend fun rotateBotWebhook(
        botId: String,
        webhookId: String,
    ): Result<BotWebhookSecretResult> = runCatching {
        val result = client.rotateBotWebhook(botId, webhookId)
        hostCache.apply(HostEventMessage.BotChanged(result.bot))
        publishCache()
        persistLists()
        result
    }

    /** Removes a Bot webhook (`bots.webhookRemove`). */
    suspend fun removeBotWebhook(botId: String, webhookId: String): Result<BotView> = runCatching {
        val updated = client.removeBotWebhook(botId, webhookId)
        hostCache.apply(HostEventMessage.BotChanged(updated))
        publishCache()
        persistLists()
        updated
    }

    /** Updates a project's custom icon (or resets it to the default folder when [icon] is null). */
    suspend fun updateProjectIcon(projectPath: String, icon: ProjectIcon?): Result<Project> =
        runCatching {
            val updated = client.updateProjectIcon(projectPath, icon)
            hostCache.upsertProject(updated)
            publishCache()
            persistLists()
            updated
        }

    /** Updates project metadata (display name, folders, or custom icon) on the host. */
    suspend fun updateProject(
        projectPath: String,
        name: FieldPatch<String?> = FieldPatch.Unchanged,
        folders: List<String>? = null,
        icon: FieldPatch<ProjectIcon?> = FieldPatch.Unchanged,
    ): Result<Project> =
        runCatching {
            val updated = client.updateProject(
                path = projectPath,
                name = name,
                folders = folders,
                icon = icon,
            )
            hostCache.upsertProject(updated)
            publishCache()
            persistLists()
            updated
        }

    /** Number of routines with active or queued persistent update jobs (internal for testing). */
    internal fun activeRoutineUpdateCount(): Int = synchronized(routineUpdateLock) {
        routineUpdateTails.size
    }

    private fun showGlobalToast(message: String) {
        val sink = onToast
        if (sink != null) {
            sink(message)
        } else {
            app?.showToast(message)
        }
    }

    /**
     * Persists [changes] for [routineId] on this host's long-lived [scope] so edits triggered
     * immediately before or during screen disposal still reach the host after the screen leaves
     * composition.
     *
     * Updates for the same [routineId] run sequentially in submission order so an earlier
     * in-flight RPC cannot overwrite a newer save, and per-routine tail tracking is evicted as
     * soon as the last queued job finishes. On RPC failure, a global toast is shown using
     * [fallbackErrorMessage] when the error has no message.
     */
    fun updateRoutine(
        routineId: String,
        changes: List<RoutineChange>,
        fallbackErrorMessage: String = if (KettuStrings.isChinese()) "保存修改失败" else "Failed to save routine",
    ): Deferred<Result<Routine>> {
        val result = CompletableDeferred<Result<Routine>>()
        if (changes.isEmpty()) {
            result.complete(Result.failure(IllegalArgumentException("Routine changes must not be empty")))
            return result
        }
        if (!isOnline) {
            result.complete(Result.failure(HostRpcException("offline", "Host is offline")))
            return result
        }
        val changesSnapshot = changes.toList()
        val job = synchronized(routineUpdateLock) {
            if (!scope.isActive) {
                result.cancel(CancellationException("Host scope is stopped"))
                return result
            }
            val previousJob = routineUpdateTails[routineId]
            val nextJob = scope.launch(start = CoroutineStart.LAZY) {
                try {
                    var prev = previousJob
                    prev?.join()
                    prev = null
                    val outcome = try {
                        Result.success(client.rpcUpdateRoutine(routineId, changesSnapshot))
                    } catch (e: CancellationException) {
                        throw e
                    } catch (t: Throwable) {
                        Result.failure(t)
                    }
                    outcome.onFailure { err ->
                        val message = err.message?.takeIf { it.isNotBlank() } ?: fallbackErrorMessage
                        showGlobalToast(message)
                    }
                    result.complete(outcome)
                } catch (e: CancellationException) {
                    result.cancel(e)
                    throw e
                }
            }
            routineUpdateTails[routineId] = nextJob
            nextJob
        }
        job.invokeOnCompletion { cause ->
            synchronized(routineUpdateLock) {
                if (routineUpdateTails[routineId] === job) {
                    routineUpdateTails.remove(routineId)
                }
            }
            if (!result.isCompleted) {
                result.cancel(
                    cause as? CancellationException
                        ?: CancellationException("Routine update cancelled", cause),
                )
            }
        }
        job.start()
        return result
    }

    /**
     * Cancels a pending MCP OAuth or device-code login session (`market.cancelConnect`) on this
     * host's long-lived [scope] so dismissing or disposing a sign-in dialog never aborts the
     * cancel RPC along with the dialog's local coroutine scope.
     */
    fun cancelMarketConnect(loginId: String): Job? {
        if (loginId.isBlank() || !scope.isActive) return null
        return scope.launch {
            try {
                client.cancelConnect(loginId)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                // Best-effort host cleanup; ignore offline or already-finished login errors.
            }
        }
    }

    /** What to say of a message that went out and got no answer: neither done nor failed. */
    val unsureWords: String
        get() = KettuStrings.tf("%@ didn't answer, so this message may have arrived. It stays here for now.", state.value.name)

    /** What to say of a failed send that keeps no draft; nothing of one the app gave up itself. */
    fun sendFailureWords(error: Throwable): String? = when {
        error is CancellationException -> null
        PendingSend.mayHaveArrived(error) ->
            KettuStrings.tf("%@ didn't answer, so the message may have arrived.", state.value.name)
        else -> error.message
    }

    fun reportActionError(message: String?) {
        if (!message.isNullOrBlank()) {
            _state.update { it.copy(actionError = message) }
        }
    }

    fun clearActionError() {
        _state.update { it.copy(actionError = null) }
    }

    private fun removeSessionModel(sessionId: String, releaseIdleThread: Boolean = false) {
        val removed = sessionModels.remove(sessionId) ?: return
        if (releaseIdleThread) {
            removed.releaseThreadIfIdle()
        }
        removed.dispose()
    }

    private fun disposeAllSessionModels() {
        if (sessionModels.isEmpty()) return
        val retired = sessionModels.values.toList()
        sessionModels.clear()
        retired.forEach { it.dispose() }
    }

    fun stop() {
        app?.onHostDisconnectedForPairing(id)
        refreshResetGeneration.incrementAndGet()
        sessionsSyncEpoch.incrementAndGet()
        sessionsNeedsBaselineSync = true
        clearActiveEventBuffer()
        resetSessionSummaryMutationTracking()
        cancelConflictRetryJob()
        sessionsRevision = null
        loadRenewJob?.cancel()
        refreshJob?.cancel()
        updateAdminRefreshJob?.cancel()
        notificationChoicesPreloadJob?.cancel()
        clearPendingDeleteDrafts()
        synchronized(routineUpdateLock) {
            routineUpdateTails.clear()
        }
        synchronized(gitWatchLock) {
            gitWatchTails.clear()
        }
        sessionWatches.disconnected()
        disposeAllSessionModels()
        scope.cancel()
        remote?.stop()
    }
}
