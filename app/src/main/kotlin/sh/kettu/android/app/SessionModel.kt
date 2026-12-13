package cn.sparkon.tutti.app

import androidx.compose.runtime.Stable
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.system.Traces
import cn.sparkon.tutti.ui.composer.formatAttachmentBatchError
import cn.sparkon.tutti.ui.composer.planAttachmentBatch
import cn.sparkon.tutti.ui.session.ComposeSessionDisclosures
import cn.sparkon.tutti.ui.session.createImageThumbnailDataUrl
import sh.kettu.kit.client.addAttachment
import sh.kettu.kit.client.applySessionMcp
import sh.kettu.kit.client.context
import sh.kettu.kit.client.heldAttachments
import sh.kettu.kit.client.removeAttachment
import sh.kettu.kit.client.runCommand
import sh.kettu.kit.client.sideAsk
import sh.kettu.kit.client.sideClear
import sh.kettu.kit.client.sideStop
import sh.kettu.kit.client.undoMcpChange
import sh.kettu.kit.client.workflowSuggestions
import sh.kettu.kit.client.setSessionProvider
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.AgentDefaultProviderChoice
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentProviderRouting
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.ProviderProtocol
import sh.kettu.kit.model.ProviderSelectionDecision
import sh.kettu.kit.model.SessionProviderArg
import sh.kettu.kit.model.SessionProviderTarget
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.BotSessionRef
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.ContextBreakdown
import sh.kettu.kit.model.DraftPageRef
import sh.kettu.kit.model.HostEventMessage
import sh.kettu.kit.model.LastRequest
import sh.kettu.kit.model.OptimisticSendTracker
import sh.kettu.kit.model.OutputSpeed
import sh.kettu.kit.model.PatchBatch
import sh.kettu.kit.model.PastedText
import sh.kettu.kit.model.PlanEntry
import sh.kettu.kit.model.PluginMentionRef
import sh.kettu.kit.model.PromptCacheDrop
import sh.kettu.kit.model.PromptSuggestion
import sh.kettu.kit.model.PromptSuggestionState
import sh.kettu.kit.model.QueuedPrompt
import sh.kettu.kit.model.ReplyAnnotation
import sh.kettu.kit.model.RewoundView
import sh.kettu.kit.model.RunningSendMode
import sh.kettu.kit.model.SessionBrowserTab
import sh.kettu.kit.model.extractContentDraftPayload
import sh.kettu.kit.model.extractDraftPayload
import sh.kettu.kit.model.SessionDraft
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionUsage
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.SideChatView
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ThreadState
import sh.kettu.kit.model.ToolTimes
import sh.kettu.kit.model.TurnRunState
import sh.kettu.kit.model.UnsentMessage
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.WorkflowSuggestion
import sh.kettu.kit.model.applyConfigOptionPick
import sh.kettu.kit.model.formatBotHandoffResources
import sh.kettu.kit.model.matchLeadingBotHandoff
import sh.kettu.kit.model.showing

/** Selection emitted when the user picks a custom provider model or official model in the picker. */
data class ModelPickerProviderSelection(
    val provider: HostModelProvider?,
    val protocol: ProviderProtocol?,
    val modelId: String,
    val modelName: String,
)

/** Composer notice banner state for a pending next-turn or staged handoff provider switch. */
data class SessionProviderNotice(
    val target: SessionProviderTarget,
    val targetProviderName: String,
    val targetModelName: String,
    val mode: Mode,
    val previousProvider: SessionProviderView?,
    val previousModelValue: String,
) {
    enum class Mode {
        SAME_PROTOCOL,
        HANDOFF,
    }
}

/**
 * Seeds sensible initial option values (remembered/default model, effort, model_config, and speed)
 * for a staged agent handoff so the first turn uses the target agent's displayed settings.
 */
internal fun seedPendingSwitchOptions(
    agentId: String,
    agentOptions: List<AgentOptions>,
): Map<String, ConfigValue> {
    val entry = agentOptions.firstOrNull { it.agentId == agentId } ?: return emptyMap()
    val resolved = entry.startConfig()
    val seeded = LinkedHashMap<String, ConfigValue>()
    for (opt in resolved) {
        val shouldSeed = opt.category == ConfigOption.Category.MODEL ||
            opt.category == ConfigOption.Category.THOUGHT_LEVEL ||
            opt.category == ConfigOption.Category.MODEL_CONFIG ||
            opt.isSpeedOption
        if (!shouldSeed) continue
        val value = opt.value
        if (value is ConfigValue.Text && value.value.isBlank()) continue
        if (!opt.takes(value)) continue
        seeded[opt.id] = value
    }
    return seeded
}

/**
 * Resolves the config options displayed while staging a switch to [targetAgentId], overlaying
 * [pendingPicks] on top of the host's cached defaults/remembered options for that target agent.
 */
internal fun resolvePendingSwitchOptions(
    targetAgentId: String,
    pendingPicks: Map<String, ConfigValue>,
    agentOptions: List<AgentOptions>,
): List<ConfigOption> {
    val entry = agentOptions.firstOrNull { it.agentId == targetAgentId } ?: return emptyList()
    return entry.startConfig(pendingPicks)
}

/** 单个会话页完整可观察状态快照。 */
data class SessionUiState(
    val ref: SessionRef,
    val summary: SessionSummary? = null,
    val thread: ThreadState? = null,
    /** 每次对话线程状态发生变化递增的修订号，用于原地更新补丁时驱动状态流发射。 */
    val threadRevision: Long = thread?.revision ?: 0L,
    /** Increments whenever a full snapshot or resync replaces the thread state. */
    val snapshotRevision: Long = 0L,
    /** 当前帧凝固的不可变对话条目快照。 */
    val entries: List<ThreadEntry> = thread?.entries ?: emptyList(),
    /** 当前帧凝固的主机完整会话视图。 */
    val sessionView: SessionView? = thread?.session,
    /** 当前帧凝固的历史分页游标。 */
    val olderCursor: Int? = thread?.older,
    /** 当前帧凝固的快照头自带 Plan 条目。 */
    val snapshotPlanEntry: PlanEntry? = thread?.planEntry,
    val suggestions: List<WorkflowSuggestion> = emptyList(),
    val loading: Boolean = false,
    val loadingOlder: Boolean = false,
    /** Why the session could not be opened, as its page says it. */
    val error: String? = null,
    val draft: String = "",
    val pasted: List<PastedText> = emptyList(),
    val attachments: List<Attachment> = emptyList(),
    /** Pictures and files being read and added on the host for the draft. */
    val uploading: Int = 0,
    /** Validation or upload errors from the latest attachment batch. */
    val attachmentErrors: List<String> = emptyList(),
    val pendingFiles: List<String> = emptyList(),
    val pendingPluginMentions: List<PluginMentionRef> = emptyList(),
    /** Open browser tabs referenced via `@page:` mentions or the surfaces panel. */
    val pendingPages: List<ContentRef.Page> = emptyList(),
    val annotations: List<ReplyAnnotation> = emptyList(),
    /** Active inline next-message suggestion from the host after dismissal/send-hold filtering. */
    val activeSuggestion: String? = null,
    /** True while an optimistic send is holding the current suggestion hidden. */
    val suggestionHoldingSend: Boolean = false,
    val unsent: List<UnsentMessage> = emptyList(),
    val sentHistory: List<String> = emptyList(),
    val contextBreakdown: ContextBreakdown? = null,
    val activeRequestIndex: Int = 0,
    val replyInsteadMode: Boolean = false,
    val findQuery: String = "",
    val findOpen: Boolean = false,
    val pendingSwitchAgentId: String? = null,
    /** Staged target agent config picks (model, effort, speed, mode) sent with `sessions.switchAgent`. */
    val pendingSwitchOptions: Map<String, ConfigValue> = emptyMap(),
    /** Staged provider override for `sessions.switchAgent` (handoff or cross-agent switch). */
    val pendingSwitchProvider: SessionProviderArg? = null,
    /** True while `sessions.setProvider` is in flight so `optimisticProvider` takes UI precedence. */
    val hasOptimisticProvider: Boolean = false,
    val optimisticProvider: SessionProviderView? = null,
    /** Banner state for an active next-turn or staged handoff provider switch. */
    val providerSwitchNotice: SessionProviderNotice? = null,
    val summarizeBeforeSwitch: Boolean = true,
    val openedElsewhere: List<String> = emptyList(),
    /** Optimistic config-option picks applied immediately while `sessions.setConfigOption` settles. */
    val pendingConfigPicks: Map<String, ConfigValue> = emptyMap(),
    /** Cached per-model effort options for optimistic `showing(...)` while model switches settle. */
    val pendingAgentLevels: Map<String, ConfigOption> = emptyMap(),
    /** Cached model IDs that expose no reasoning effort level for optimistic `showing(...)`. */
    val pendingAgentNoLevels: List<String> = emptyList(),
    val answers: SessionAnswers = SessionAnswers(),
    /** Queued prompt id currently in flight for `sessions.sendNow`, preventing duplicate taps. */
    val sendingQueuedPromptId: String? = null,
    /** True while `sessions.rewind` is in flight, preventing duplicate edit-from-here requests. */
    val rewinding: Boolean = false,
    /** True while `sessions.putBack` is in flight, disabling the Put back button. */
    val puttingBack: Boolean = false,
    /** True while `sessions.retry` is in flight, preventing duplicate retry requests. */
    val retryingTurn: Boolean = false,
    /** True while a notice Resume action (`sessions.queue("Continue")`) is in flight. */
    val resumingTurn: Boolean = false,
    /** Increments whenever an MCP check, tool-change, or connection event arrives from the host. */
    val mcpEventRevision: Long = 0L,
) {
    /** True while a notice card recovery action (Retry / Resume) is currently in flight. */
    val noticeActionBusy: Boolean
        get() = retryingTurn || resumingTurn
    /** The composer holds something to send. */
    val hasDraftPayload: Boolean
        get() = draft.isNotBlank() || pasted.isNotEmpty() || attachments.isNotEmpty() ||
            pendingFiles.isNotEmpty() || pendingPluginMentions.isNotEmpty() ||
            pendingPages.isNotEmpty() || annotations.isNotEmpty()

    /** Active set-aside turns from Edit from here until the next send or Put back. */
    val rewound: RewoundView?
        get() = sessionView?.rewound

    /** Whether this session already has at least one recorded user turn. */
    val hasTurns: Boolean
        get() = olderCursor != null || entries.any { it is ThreadEntry.User }

    /** Authoritative provider recorded on the host for this session (null when official). */
    val baseProvider: SessionProviderView?
        get() = sessionView?.provider ?: summary?.provider

    /** Effective provider shown in the composer model chip and model picker. */
    val effectiveProvider: SessionProviderView?
        get() {
            if (pendingSwitchAgentId != null) {
                return pendingSwitchProvider?.viewOrNull
            }
            return AgentProviderRouting.resolveEffectiveProvider(
                hasOptimistic = hasOptimisticProvider,
                optimistic = optimisticProvider,
                pendingProvider = sessionView?.pendingProvider,
                localSwitch = providerSwitchNotice?.target,
                sessionProvider = baseProvider,
            )
        }

    /** Session config options overlaid with optimistic picks and dynamic custom-provider effort. */
    fun resolvedConfigOptions(
        providers: List<HostModelProvider>,
        agentOptions: List<AgentOptions>,
    ): List<ConfigOption> {
        val shown = configOptions
        val activeProv = effectiveProvider ?: return shown
        val currentAgentId = sessionView?.agentId ?: summary?.agentId ?: return shown
        val providerRecord = providers.firstOrNull { it.id == activeProv.providerId }
        val knownLevels = agentOptions.firstOrNull { it.agentId == currentAgentId }?.levels
        val currentEffort = shown.firstOrNull {
            it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean
        }
        val effortId = AgentProviderRouting.effortOptionId(currentAgentId)
        val pickedEffort = effortId?.let { (pendingConfigPicks[it] as? ConfigValue.Text)?.value }
        val resolvedEffort = AgentProviderRouting.resolveEffortOption(
            agentId = currentAgentId,
            providerView = activeProv,
            providerRecord = providerRecord,
            knownLevels = knownLevels,
            fallbackOption = currentEffort,
            pickedValue = pickedEffort,
        )
        return if (resolvedEffort != null) {
            val idx = shown.indexOfFirst { it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean }
            if (idx >= 0) {
                shown.mapIndexed { i, opt -> if (i == idx) resolvedEffort else opt }
            } else {
                val modelIdx = shown.indexOfFirst { it.category == ConfigOption.Category.MODEL }
                val insertAt = if (modelIdx >= 0) modelIdx + 1 else shown.size
                shown.toMutableList().apply { add(insertAt, resolvedEffort) }
            }
        } else {
            val modelMeta = providerRecord?.models?.firstOrNull { it.id == activeProv.model }
            if (modelMeta?.reasoning == false) {
                shown.filterNot { it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean }
            } else {
                shown
            }
        }
    }

    /** Session config options overlaid with any in-flight optimistic selections. */
    val configOptions: List<ConfigOption>
        get() {
            val base = sessionView?.config ?: emptyList()
            return if (pendingConfigPicks.isEmpty()) {
                base
            } else {
                base.showing(
                    picks = pendingConfigPicks,
                    levels = pendingAgentLevels,
                    noLevels = pendingAgentNoLevels,
                )
            }
        }

    /** 当前会话中待发送排队消息列表。 */
    val queuedPrompts: List<QueuedPrompt>
        get() = sessionView?.queue ?: emptyList()

    /** 当前会话上下文使用量。 */
    val sessionUsage: SessionUsage?
        get() = sessionView?.usage

    /** 当前输出速率统计。 */
    val outputSpeed: OutputSpeed?
        get() = sessionView?.speed

    /** Latest main-thread model request reported by the host, used for real cache hit rate. */
    val lastRequest: LastRequest?
        get() = sessionView?.lastRequest

    /** Ephemeral prompt cache hit drop observed after the latest completed turn, if any. */
    val cacheDrop: PromptCacheDrop?
        get() = sessionView?.cacheDrop

    /** 侧聊视图。 */
    val sideChat: SideChatView?
        get() = sessionView?.sideChat

    /** 最新 Plan 进度条目（优先对话流末尾 Plan，否则快照头自带 planEntry）。 */
    val plan: PlanEntry?
        get() = entries.asReversed().firstNotNullOfOrNull { (it as? ThreadEntry.Plan)?.entry }
            ?: snapshotPlanEntry

    /** 是否还可以向上加载更早历史页。 */
    val hasOlder: Boolean
        get() = olderCursor != null

    /** 返回同步了最新线程修订号与不可变条目快照的新 UI 状态。 */
    internal fun withThread(next: ThreadState?): SessionUiState = copy(
        thread = next,
        threadRevision = next?.revision ?: 0L,
        entries = next?.entries ?: emptyList(),
        sessionView = next?.session,
        olderCursor = next?.older,
        snapshotPlanEntry = next?.planEntry,
    )

    /** Every request in the session that waits for an answer, workflow suggestions included. */
    val waitingRequests: List<ThreadRequest>
        get() {
            val fromEntries = entries.mapNotNull { it.toPendingRequest() }
            val fromSuggestions = suggestions
                .filter { it.answer is WorkflowSuggestion.Answer.Waiting }
                .map { ThreadRequest.WorkflowProposal(it) }
            return fromEntries + fromSuggestions
        }

    /** The waiting requests to show, leaving out those answered on this device. */
    val pendingRequests: List<ThreadRequest>
        get() = answers.showing(waitingRequests)

    /** True when parked waiting only on a background task rather than actively generating. */
    val isWaitingBackground: Boolean
        get() = sessionView?.isWaitingBackground == true

    /** True when a turn is actively running or awaiting approval (excludes parked background waits). */
    val isRunning: Boolean
        get() = if (sessionView != null) {
            sessionView.isActivelyRunning
        } else {
            summary?.status?.isRunning == true || summary?.turnStartedAt != null
        }

    /** True when outgoing messages should route through `sessions.queue` (active turn or background wait). */
    val shouldQueueDelivery: Boolean
        get() = sessionView?.status?.isRunning == true ||
            (sessionView == null && (summary?.status?.isRunning == true || summary?.turnStartedAt != null))

    /** Turn-level run state controlling closing item settlement (`ChangesCard`, `Worked for`). */
    val turnRunState: TurnRunState
        get() = sessionView?.turnRunState ?: if (isRunning) TurnRunState.RUNNING else TurnRunState.IDLE
}

/**
 * 单个会话页的状态控制器（1:1 复刻 iOS SessionModel.swift）：
 * - 点开即拉取最新一屏半并立刻展示离线缓存，不阻塞首帧
 * - 实时应用流式补丁批处理，不触发无意义全量重建
 * - 支持离线队列、排队/立即插话、全量 15 种请求回答、模型/模式切换、换 Agent、侧聊与上翻加载更早历史
 */
@Stable
class SessionModel(
    val ref: SessionRef,
    private val host: HostModel,
    /** 流式补丁按帧合批窗口（毫秒），默认为 16 ms（约 60 fps 一帧）。 */
    private val patchCoalesceMs: Long = DEFAULT_PATCH_COALESCE_MS,
    private val nowMs: () -> Long = { System.currentTimeMillis() },
) {
    companion object {
        internal const val DEFAULT_PATCH_COALESCE_MS = 16L
        /** Throttle interval (ms) for pre-warming an idle agent when typing (matches desktop 60 s). */
        internal const val ATTACH_EARLY_THROTTLE_MS = 60_000L
        /** Maximum live patch batches buffered while a snapshot is in flight before forcing a resync. */
        internal const val MAX_EARLY_PATCHES = 256
    }

    private val scope = CoroutineScope(SupervisorJob() + host.dispatcher)

    private val saved: SessionDraft? = host.readDraft(ref.sessionId)

    private val _state = MutableStateFlow(
        SessionUiState(
            ref = ref,
            summary = host.sessionSummary(ref.sessionId),
            answers = host.answers.of(ref.sessionId),
        ).restoring(saved),
    )
    val state: StateFlow<SessionUiState> = _state.asStateFlow()

    var lastClosedAtMs: Long = 0L
        private set

    /** A watch went to the host and no unwatch since, so leaving unwatches even while it opens. */
    private var watchSent = false
    private var watching = false
    private var openOnScreen = false
    /** True once the current thread state came from a live host snapshot (not stale disk cache). */
    private var hasLiveThread = false
    /** True once the held thread originated from a live host snapshot, even across close/reopen. */
    private var threadFromHost = false
    /** True while a snapshot load (`watchAndOpen` or `snapshot`) is in flight; incoming patches buffer in [earlyPatches]. */
    private var awaitingSnapshot = false
    /** Monotonic generation counter to discard superseded snapshot, cache, or older-page completions. */
    private var snapshotGeneration = 0L
    private var snapshotJob: Job? = null
    private var cacheJob: Job? = null
    /** Live patch batches received while a snapshot is in flight, replayed after the snapshot lands. */
    private val earlyPatches = ArrayList<PatchBatch>()
    private var earlyPatchesOverflowed = false
    /** Messages on their way to the host, here or from the unsent list. */
    private var sending = 0
    private var flushing = false
    /** Attachments restored with the draft are checked with the host once, as it keeps them. */
    private var attachmentsChecked = saved?.attachments.isNullOrEmpty()
    /** 当前帧窗口内待合并应用的补丁批次队列。 */
    private val pendingPatches = ArrayList<PatchBatch>()
    private var patchFlushJob: Job? = null
    private var lastPatchFlushMs: Long = 0L
    private var lastAttachEarlyMs: Long = 0L
    /** Serializes `sessions.setConfigOption` calls so model switches settle before speed/effort updates. */
    private val configOptionMutex = Mutex()
    /** 本地乐观发送气泡状态追踪器，等待主机真实回声原位无感替换。 */
    private val optimistic = OptimisticSendTracker()
    /** 客户端观测的工具调用执行起止时间追踪器，用于运行中卡片实时耗时展示。 */
    private val toolTimes = ToolTimes()
    /** Per-session inline next-message suggestion state (dismissal + optimistic send holds). */
    private val promptSuggestion = PromptSuggestionState()
    /** Per-ID instant disclosure state isolated per row for LazyColumn tool/thought/work/changes rows. */
    val disclosures = ComposeSessionDisclosures()
    /** Request ID requested by a notification jump, applied as soon as that request is present. */
    private var pendingFocusRequestId: String? = null

    /** Focuses a specific pending request by its answer key, deferring until the snapshot loads if needed. */
    fun focusPendingRequest(requestId: String) {
        val clean = requestId.trim()
        if (clean.isEmpty()) return
        pendingFocusRequestId = clean
        _state.update { applyPendingFocusRequest(it) }
    }

    private fun applyPendingFocusRequest(cur: SessionUiState): SessionUiState {
        val targetId = pendingFocusRequestId ?: return cur
        val idx = cur.pendingRequests.indexOfFirst { it.answerKey == targetId }
        if (idx < 0) return cur
        pendingFocusRequestId = null
        return if (cur.activeRequestIndex == idx) cur else cur.copy(activeRequestIndex = idx)
    }

    private fun syncSuggestion(cur: SessionUiState): SessionUiState {
        val view = cur.sessionView
        promptSuggestion.observe(
            suggestion = view?.suggestion,
            isRunning = cur.isRunning,
        )
        val nextActive = promptSuggestion.activeRawSuggestion()
        val holding = promptSuggestion.isHoldingForSend
        return if (cur.activeSuggestion == nextActive && cur.suggestionHoldingSend == holding) {
            cur
        } else {
            cur.copy(activeSuggestion = nextActive, suggestionHoldingSend = holding)
        }
    }

    /** Dismisses the currently displayed inline next-message suggestion locally. */
    fun dismissSuggestion() {
        promptSuggestion.dismiss()
        _state.update { syncSuggestion(it) }
    }

    /** 查询指定工具调用的客户端观测启动时间戳（毫秒，未观测到或已结束时返回 null）。 */
    fun toolStartMillis(entryId: String): Long? = toolTimes.startMillis(entryId)

    /** 查询指定工具调用的客户端观测执行耗时（毫秒，尚未结束或未完整观测时返回 null）。 */
    fun toolDurationMillis(entryId: String): Long? = toolTimes.durationMillis(entryId)

    /** Whether the session's page is open. */
    val isOnScreen: Boolean
        get() = openOnScreen

    /** Messages not sent yet or still on their way, which a recycled model would drop. */
    val holdsUnsentWork: Boolean
        get() = _state.value.unsent.isNotEmpty() || _state.value.uploading > 0 || sending > 0 || flushing || optimistic.hasPending

    /** 在非 Unconfined 调度器下把耗时 I/O 或 JSON 解析切离主线程，单元测试保持同步确定性。 */
    private suspend fun <T> runOffMain(dispatcher: CoroutineDispatcher, block: () -> T): T =
        if (host.dispatcher == Dispatchers.Unconfined) {
            block()
        } else {
            withContext(dispatcher) { block() }
        }

    /** Releases off-screen idle thread memory while preserving draft and summary. */
    internal fun releaseThreadIfIdle(): Boolean {
        if (openOnScreen || watchSent || watching || awaitingSnapshot || holdsUnsentWork || _state.value.thread == null) {
            return false
        }
        snapshotGeneration += 1L
        snapshotJob?.cancel()
        snapshotJob = null
        cacheJob?.cancel()
        cacheJob = null
        hasLiveThread = false
        threadFromHost = false
        clearEarlyPatches()
        discardPendingPatches()
        _state.update { it.withThread(null).copy(contextBreakdown = null) }
        return true
    }

    /** Opens the session, shows cached entries while loading, and subscribes to live host patches. */
    fun open() {
        openOnScreen = true
        lastClosedAtMs = 0L
        host.onSessionShown(ref.sessionId)
        host.ensureBrowserTabs(ref.sessionId)
        startSnapshotLoad(
            watchAndOpen = true,
            loadCacheIfMissing = true,
            clearError = true,
            runPostOpenTasks = true,
            invalidateLiveOnFailure = false,
            traceOpen = true,
        )
    }

    /** Leaves the session screen and unregisters the active patch watch. */
    fun close() {
        if (hasLiveThread) {
            flushPendingPatches(triggerReloadOnFailure = false)
        } else {
            discardPendingPatches()
        }
        openOnScreen = false
        lastClosedAtMs = nowMs()
        watching = false
        hasLiveThread = false
        awaitingSnapshot = false
        snapshotGeneration += 1L
        snapshotJob?.cancel()
        snapshotJob = null
        cacheJob?.cancel()
        cacheJob = null
        clearEarlyPatches()
        host.onSessionHidden(ref.sessionId)
        if (watchSent) {
            watchSent = false
            scope.launch { runCatching { host.client.unwatch(ref.sessionId) } }
        }
    }

    /**
     * Called after the host reconnects with a fresh session (not resumed): re-subscribes and
     * refreshes the latest snapshot if this session is currently open on screen, and flushes any
     * queued offline messages.
     */
    fun onHostReconnected() {
        val wasActive = openOnScreen || watching
        watching = false
        hasLiveThread = false
        if (wasActive) {
            open()
        } else {
            flushOfflineOutbox()
        }
    }

    /**
     * Called when the host resumes an existing session or the app returns to foreground while
     * online: if this session is on screen without a live snapshot or active watch (for example
     * an earlier `open()` failed while offline), re-opens it; otherwise flushes queued messages.
     */
    fun onHostResumed() {
        if (openOnScreen && (!hasLiveThread || !watching) && (!awaitingSnapshot || snapshotJob?.isActive != true)) {
            open()
        } else {
            flushOfflineOutbox()
        }
    }

    /**
     * Called when the host emits `resync` (for example after the remote outbox dropped queued
     * patches on a busy session): invalidates the live sequence and reloads the latest snapshot.
     */
    fun resync() {
        if (!openOnScreen && !watching) return
        hasLiveThread = false
        startSnapshotLoad(
            watchAndOpen = !watching && openOnScreen,
            loadCacheIfMissing = false,
            clearError = false,
            runPostOpenTasks = false,
            invalidateLiveOnFailure = true,
            traceOpen = false,
        )
    }

    /** Reads the page before the first entry: the job ends once it landed or failed; null when none is asked for. */
    fun loadOlderPage(): Job? {
        if (!hasLiveThread || awaitingSnapshot) return null
        val thread = _state.value.thread ?: return null
        val before = thread.older ?: return null
        if (_state.value.loadingOlder) return null
        val generation = snapshotGeneration
        // Set before the job starts, so a second ask right after this one finds it loading.
        _state.update { it.copy(loadingOlder = true) }
        return scope.launch {
            runCatching {
                val page = host.client.page(ref.sessionId, before = before)
                if (generation != snapshotGeneration || !hasLiveThread) {
                    _state.update { it.copy(loadingOlder = false) }
                    return@runCatching
                }
                flushPendingPatches()
                if (generation != snapshotGeneration || !hasLiveThread) {
                    _state.update { it.copy(loadingOlder = false) }
                    return@runCatching
                }
                val cur = _state.value.thread
                if (cur == null || cur.older != before) {
                    _state.update { it.copy(loadingOlder = false) }
                    return@runCatching
                }
                cur.applyPage(page)
                _state.update { it.withThread(cur).copy(loadingOlder = false) }
                host.cacheThread(cur)
            }.onFailure { err ->
                _state.update { it.copy(loadingOlder = false) }
                if (err is CancellationException) throw err
            }
        }
    }

    /** 处理来自主机的会话级增量事件。 */
    fun handleHostEvent(event: HostEventMessage) {
        when (event) {
            is HostEventMessage.SessionSummaryUpdated -> {
                if (event.summary.id == ref.sessionId) {
                    flushPendingPatches()
                    _state.update { syncSuggestion(it.copy(summary = event.summary)) }
                }
            }
            is HostEventMessage.SessionPatches -> {
                if (event.batch.sessionId == ref.sessionId) {
                    enqueuePatchBatch(event.batch)
                }
            }
            is HostEventMessage.McpCheckChanged,
            is HostEventMessage.McpToolsChanged,
            is HostEventMessage.MarketConnectionChanged,
            -> {
                _state.update { it.copy(mcpEventRevision = it.mcpEventRevision + 1L) }
            }
            is HostEventMessage.Other -> {
                val suggestion = WorkflowSuggestion.fromEvent(event.json)
                if (suggestion != null && suggestion.sessionId == ref.sessionId) {
                    flushPendingPatches()
                    _state.update { cur ->
                        val nextList = cur.suggestions.filterNot { it.id == suggestion.id } + suggestion
                        cur.copy(suggestions = nextList)
                    }
                }
            }
            else -> Unit
        }
    }

    /** Coalesces streaming patch batches per frame while buffering patches arriving mid-snapshot. */
    private fun enqueuePatchBatch(batch: PatchBatch) {
        if (awaitingSnapshot) {
            bufferEarlyPatch(batch)
            return
        }
        if (!hasLiveThread || _state.value.thread == null) {
            // Never apply live patches onto a stale cached or closed thread; reload a live snapshot instead.
            if (openOnScreen || watching) {
                if (snapshotJob?.isActive != true) {
                    reloadSnapshot(invalidateLiveOnFailure = true)
                }
                if (awaitingSnapshot) {
                    bufferEarlyPatch(batch)
                }
            }
            return
        }
        pendingPatches.add(batch)
        if (patchCoalesceMs <= 0L || host.dispatcher == Dispatchers.Unconfined) {
            flushPendingPatches()
            return
        }
        val now = nowMs()
        val elapsed = now - lastPatchFlushMs
        if (patchFlushJob == null && (lastPatchFlushMs == 0L || elapsed >= patchCoalesceMs)) {
            flushPendingPatches()
            return
        }
        if (patchFlushJob == null) {
            val waitMs = (patchCoalesceMs - elapsed).coerceAtLeast(1L)
            patchFlushJob = scope.launch {
                delay(waitMs)
                patchFlushJob = null
                flushPendingPatches()
            }
        }
    }

    private fun bufferEarlyPatch(batch: PatchBatch) {
        if (earlyPatchesOverflowed) return
        if (earlyPatches.size >= MAX_EARLY_PATCHES) {
            earlyPatches.clear()
            earlyPatchesOverflowed = true
            return
        }
        earlyPatches.add(batch)
    }

    private fun clearEarlyPatches() {
        earlyPatches.clear()
        earlyPatchesOverflowed = false
    }

    /** Flushes queued patch batches onto the live thread in place, resyncing on any sequence gap. */
    internal fun flushPendingPatches(triggerReloadOnFailure: Boolean = true) {
        patchFlushJob?.cancel()
        patchFlushJob = null
        if (pendingPatches.isEmpty()) return
        val batches = pendingPatches.toList()
        pendingPatches.clear()
        if (!hasLiveThread) return
        val cur = _state.value.thread ?: return
        lastPatchFlushMs = nowMs()
        Traces.section(Traces.APPLY_PATCHES) {
            runCatching {
                cur.apply(batches, partial = cur.older != null)
                optimistic.onPatchesApplied(cur, batches, host.ownDeviceId)
                toolTimes.observe(cur, nowMs())
                _state.update { applyPendingFocusRequest(syncSuggestion(it.withThread(cur))) }
                host.cacheThread(cur)
            }.onFailure {
                // Sequence gap or patch mismatch: invalidate live state and fetch a fresh snapshot.
                hasLiveThread = false
                if (triggerReloadOnFailure && (openOnScreen || watching)) {
                    reloadSnapshot(invalidateLiveOnFailure = true)
                }
            }
        }
    }

    /** Discards queued frame-coalesced patches before adopting a replacement snapshot. */
    private fun discardPendingPatches() {
        patchFlushJob?.cancel()
        patchFlushJob = null
        pendingPatches.clear()
    }

    fun reloadSnapshot(preserveHistory: Boolean = true) {
        reloadSnapshot(invalidateLiveOnFailure = false, preserveHistory = preserveHistory)
    }

    private fun reloadSnapshot(
        invalidateLiveOnFailure: Boolean,
        preserveHistory: Boolean = true,
    ) {
        startSnapshotLoad(
            watchAndOpen = !watching && openOnScreen,
            loadCacheIfMissing = false,
            clearError = false,
            runPostOpenTasks = false,
            invalidateLiveOnFailure = invalidateLiveOnFailure,
            traceOpen = false,
            preserveHistory = preserveHistory,
        )
    }

    private fun startSnapshotLoad(
        watchAndOpen: Boolean,
        loadCacheIfMissing: Boolean,
        clearError: Boolean,
        runPostOpenTasks: Boolean,
        invalidateLiveOnFailure: Boolean,
        traceOpen: Boolean,
        preserveHistory: Boolean = true,
    ) {
        snapshotGeneration += 1L
        val generation = snapshotGeneration
        snapshotJob?.cancel()
        cacheJob?.cancel()
        cacheJob = null
        discardPendingPatches()
        awaitingSnapshot = true
        clearEarlyPatches()

        val unconfined = host.dispatcher == Dispatchers.Unconfined
        if (loadCacheIfMissing && unconfined && _state.value.thread == null) {
            val cached = host.readCachedThread(ref.sessionId)
            val cachedThread = cached?.let { runCatching { ThreadState.fromCached(it) }.getOrNull() }
            if (cachedThread != null) {
                optimistic.onSnapshotLoaded(cachedThread, host.ownDeviceId)
                toolTimes.observe(cachedThread, nowMs())
                _state.update {
                    it.withThread(cachedThread).copy(summary = host.sessionSummary(ref.sessionId) ?: it.summary)
                }
            }
        }
        if (watchAndOpen) {
            watchSent = true
        }

        snapshotJob = scope.launch {
            if (clearError) {
                _state.update { it.copy(loading = it.thread == null, error = null) }
            }
            if (loadCacheIfMissing && !unconfined && _state.value.thread == null) {
                cacheJob = launch {
                    val cachedThread = runCatching {
                        withContext(Dispatchers.IO) {
                            host.readCachedThread(ref.sessionId)?.let { ThreadState.fromCached(it) }
                        }
                    }.getOrNull()
                    if (cachedThread != null && generation == snapshotGeneration && !hasLiveThread) {
                        optimistic.onSnapshotLoaded(cachedThread, host.ownDeviceId)
                        toolTimes.observe(cachedThread, nowMs())
                        _state.update { cur ->
                            if (cur.thread == null && generation == snapshotGeneration && !hasLiveThread) {
                                cur.withThread(cachedThread).copy(
                                    summary = host.sessionSummary(ref.sessionId) ?: cur.summary,
                                    loading = false,
                                )
                            } else {
                                cur
                            }
                        }
                    }
                }
            }
            try {
                val trace = if (traceOpen) Traces.begin(Traces.OPEN_SESSION) else null
                val snapshot = try {
                    if (watchAndOpen) {
                        val s = host.client.watchAndOpen(ref.sessionId)
                        watching = watchSent
                        s
                    } else {
                        host.client.snapshot(ref.sessionId)
                    }
                } finally {
                    if (trace != null) Traces.end(Traces.OPEN_SESSION, trace)
                }
                val thread = runOffMain(Dispatchers.Default) { ThreadState.fromSnapshot(snapshot) }
                if (generation != snapshotGeneration) return@launch

                cacheJob?.cancel()
                cacheJob = null
                discardPendingPatches()

                val previousThread = _state.value.thread
                if (preserveHistory && previousThread != null) {
                    thread.preserveOlderPrefixFrom(previousThread)
                }

                // Replay any live patches buffered while the snapshot was transferring or decoding.
                var needsResync = earlyPatchesOverflowed
                if (!needsResync && earlyPatches.isNotEmpty()) {
                    val buffered = earlyPatches.sortedWith(compareBy<PatchBatch>({ it.first }, { it.seq }))
                    val replay = runCatching {
                        thread.apply(
                            buffered,
                            after = snapshot.seq,
                            partial = snapshot.older != null || thread.older != null,
                        )
                    }
                    if (replay.isFailure) {
                        needsResync = true
                    }
                }
                clearEarlyPatches()
                awaitingSnapshot = false
                hasLiveThread = true
                threadFromHost = true

                optimistic.onSnapshotLoaded(thread, host.ownDeviceId)
                toolTimes.observe(thread, nowMs())
                _state.update { cur ->
                    applyPendingFocusRequest(
                        syncSuggestion(
                            cur.withThread(thread).copy(
                                snapshotRevision = cur.snapshotRevision + 1L,
                                summary = host.sessionSummary(ref.sessionId) ?: cur.summary,
                                loading = false,
                                error = null,
                            ),
                        ),
                    )
                }
                host.cacheThread(thread)
                if (runPostOpenTasks) {
                    refreshExtras()
                    flushOfflineOutbox()
                    checkRestoredAttachments()
                }
                if (needsResync && (openOnScreen || watching)) {
                    reloadSnapshot(invalidateLiveOnFailure = true)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (err: Throwable) {
                if (generation != snapshotGeneration) return@launch
                awaitingSnapshot = false
                clearEarlyPatches()
                if (invalidateLiveOnFailure) {
                    hasLiveThread = false
                }
                if (clearError) {
                    _state.update { it.copy(loading = false, error = failureWords(err, host.state.value.name)) }
                }
            }
        }
    }

    private fun refreshExtras() {
        scope.launch {
            runCatching {
                val ctx = host.client.context(ref.sessionId)
                _state.update { it.copy(contextBreakdown = ctx) }
            }
            runCatching {
                val sug = host.client.workflowSuggestions(ref.sessionId)
                _state.update { it.copy(suggestions = sug) }
            }
        }
    }

    /** Changes what the composer holds and saves it on the device. */
    private fun editDraft(change: (SessionUiState) -> SessionUiState) {
        _state.update(change)
        val now = _state.value
        host.saveDraft(
            ref.sessionId,
            SessionDraft(
                text = now.draft,
                pasted = now.pasted,
                annotations = now.annotations,
                attachments = now.attachments,
                files = now.pendingFiles,
                pages = now.pendingPages.map { DraftPageRef.fromContentRef(it) },
                unsent = now.unsent,
                switchAgentId = now.pendingSwitchAgentId,
                switchOptions = now.pendingSwitchOptions,
                summarize = now.summarizeBeforeSwitch,
            ),
        )
    }

    /** 空闲会话开始输入时按 60 秒节流触发 `sessions.attachEarly`，减少首条消息等待 Agent 拉起耗时。 */
    private fun maybeAttachEarly(text: String) {
        if (text.isBlank() || !host.isOnline || _state.value.isRunning) return
        val now = nowMs()
        if (lastAttachEarlyMs > 0L && now - lastAttachEarlyMs < ATTACH_EARLY_THROTTLE_MS) return
        lastAttachEarlyMs = now
        scope.launch { runCatching { host.client.attachEarly(ref.sessionId) } }
    }

    fun updateDraft(text: String) {
        editDraft { it.copy(draft = text) }
        maybeAttachEarly(text)
    }

    /** Adds text after what the composer already holds, as a share does. */
    fun appendToDraft(text: String) {
        if (text.isBlank()) return
        editDraft { it.copy(draft = if (it.draft.isBlank()) text else it.draft.trimEnd() + "\n" + text) }
        maybeAttachEarly(text)
    }

    fun addAnnotation(quote: String, note: String) {
        editDraft { it.copy(annotations = it.annotations + ReplyAnnotation(quote = quote, note = note)) }
    }

    fun removeAnnotation(id: String) {
        editDraft { it.copy(annotations = it.annotations.filterNot { a -> a.id == id }) }
    }

    fun addSharedFile(path: String) {
        editDraft { it.copy(pendingFiles = (it.pendingFiles + path).distinct()) }
    }

    fun removeSharedFile(path: String) {
        editDraft { it.copy(pendingFiles = it.pendingFiles.filterNot { f -> f == path }) }
    }

    fun addPluginMention(ref: PluginMentionRef) {
        editDraft { cur ->
            val next = cur.pendingPluginMentions
                .filterNot { it.pluginId == ref.pluginId && it.source == ref.source && it.item == ref.item } + ref
            cur.copy(pendingPluginMentions = next)
        }
    }

    fun removePluginMention(ref: PluginMentionRef) {
        editDraft { cur ->
            cur.copy(
                pendingPluginMentions = cur.pendingPluginMentions.filterNot {
                    it.pluginId == ref.pluginId && it.source == ref.source && it.item == ref.item
                },
            )
        }
    }

    /** Stages a browser tab reference (`ContentRef.Page`) to send alongside the next message. */
    fun addPageMention(tab: SessionBrowserTab) {
        addPageRef(tab.ref)
    }

    /** Stages a structured [ContentRef.Page] reference, deduplicating by `tabId`. */
    fun addPageRef(ref: ContentRef.Page) {
        editDraft { cur ->
            val next = cur.pendingPages.filterNot { it.tabId == ref.tabId } + ref
            cur.copy(pendingPages = next)
        }
    }

    /** Removes a staged browser tab reference by [tabId]. */
    fun removePageRef(tabId: String) {
        editDraft { cur ->
            cur.copy(pendingPages = cur.pendingPages.filterNot { it.tabId == tabId })
        }
    }

    /**
     * Inserts `@page:<shortId>` into the composer draft and attaches [tab]'s structured page ref
     * (used when tapping an open browser tab in the Surfaces / Terminal sheet).
     */
    fun referenceBrowserTab(tab: SessionBrowserTab) {
        editDraft { cur ->
            val token = tab.mentionToken
            val nextDraft = when {
                cur.draft.contains(token) -> cur.draft
                cur.draft.isEmpty() -> "$token "
                cur.draft.last().isWhitespace() -> "${cur.draft}$token "
                else -> "${cur.draft} $token "
            }
            val nextPages = cur.pendingPages.filterNot { it.tabId == tab.id } + tab.ref
            cur.copy(draft = nextDraft, pendingPages = nextPages)
        }
        maybeAttachEarly(tab.mentionToken)
    }

    fun addPaste(text: String) {
        editDraft { it.copy(pasted = it.pasted + PastedText(text = text)) }
    }

    fun removePaste(id: String) {
        editDraft { it.copy(pasted = it.pasted.filterNot { p -> p.id == id }) }
    }

    /** Dismisses any visible attachment validation or upload error notice in the composer. */
    fun dismissAttachmentErrors() {
        _state.update { it.copy(attachmentErrors = emptyList()) }
    }

    /** Reads a picked picture or file and adds it on the host for the next message. */
    fun attach(load: suspend () -> Triple<ByteArray, String, String>, onAdded: () -> Unit = {}) {
        attachBatch(listOf(load), onAdded = onAdded)
    }

    /**
     * Reads and uploads a batch of multi-selected pictures or files sequentially, enforcing the
     * per-message attachment limit and preserving valid items when part of the batch fails.
     */
    fun attachBatch(
        loads: List<suspend () -> Triple<ByteArray, String, String>>,
        onAdded: () -> Unit = {},
    ) {
        if (loads.isEmpty()) return
        if (!host.isOnline) {
            val offlineMsg = KettuStrings.t("Host is offline")
            _state.update { it.copy(attachmentErrors = listOf(offlineMsg)) }
            host.reportActionError(offlineMsg)
            return
        }
        val cur = _state.value
        val plan = planAttachmentBatch(
            picked = loads,
            existingCount = cur.attachments.size,
            uploadingCount = cur.uploading,
        )
        val initialErrors = listOfNotNull(plan.limitMessage)
        if (plan.accepted.isEmpty()) {
            if (initialErrors.isNotEmpty()) {
                _state.update { it.copy(attachmentErrors = initialErrors) }
                host.reportActionError(formatAttachmentBatchError(initialErrors))
            }
            return
        }
        _state.update {
            it.copy(
                uploading = it.uploading + plan.accepted.size,
                attachmentErrors = initialErrors,
            )
        }
        scope.launch {
            var left = plan.accepted.size
            var addedCount = 0
            val errors = initialErrors.toMutableList()
            try {
                for (load in plan.accepted) {
                    val failure = uploadReturningError(load)
                    if (failure == null) {
                        addedCount += 1
                    } else {
                        errors += failure
                    }
                    left -= 1
                    _state.update { it.copy(uploading = (it.uploading - 1).coerceAtLeast(0)) }
                }
            } finally {
                if (left > 0) {
                    _state.update { it.copy(uploading = (it.uploading - left).coerceAtLeast(0)) }
                }
            }
            if (addedCount > 0) {
                onAdded()
            }
            if (errors.isNotEmpty()) {
                val distinctErrors = errors.distinct()
                _state.update { it.copy(attachmentErrors = distinctErrors) }
                host.reportActionError(formatAttachmentBatchError(distinctErrors))
            }
        }
    }

    /** Adds what another app shared, one file at a time so only one is held in memory. */
    fun attachShared(loads: List<suspend () -> Triple<ByteArray, String, String>>) {
        if (loads.isEmpty()) return
        val cur = _state.value
        val plan = planAttachmentBatch(
            picked = loads,
            existingCount = cur.attachments.size,
            uploadingCount = cur.uploading,
        )
        val initialErrors = listOfNotNull(plan.limitMessage)
        if (plan.accepted.isEmpty()) {
            if (initialErrors.isNotEmpty()) {
                _state.update { it.copy(attachmentErrors = initialErrors) }
                host.reportActionError(formatAttachmentBatchError(initialErrors))
            }
            return
        }
        _state.update {
            it.copy(
                uploading = it.uploading + plan.accepted.size,
                attachmentErrors = initialErrors,
            )
        }
        scope.launch {
            var left = plan.accepted.size
            val errors = initialErrors.toMutableList()
            try {
                for (load in plan.accepted) {
                    val failure = uploadReturningError(load)
                    if (failure != null) errors += failure
                    left -= 1
                    _state.update { it.copy(uploading = (it.uploading - 1).coerceAtLeast(0)) }
                }
            } finally {
                if (left > 0) _state.update { it.copy(uploading = (it.uploading - left).coerceAtLeast(0)) }
            }
            if (errors.isNotEmpty()) {
                val distinctErrors = errors.distinct()
                _state.update { it.copy(attachmentErrors = distinctErrors) }
                host.reportActionError(formatAttachmentBatchError(distinctErrors))
            }
        }
    }

    /** Uploads one attachment on the host; returns null on success or a user-facing error message. */
    private suspend fun uploadReturningError(load: suspend () -> Triple<ByteArray, String, String>): String? =
        try {
            val (bytes, mimeType, name) = load()
            val thumb = if (host.dispatcher == Dispatchers.Unconfined) {
                createImageThumbnailDataUrl(bytes, mimeType)
            } else {
                withContext(Dispatchers.Default) { createImageThumbnailDataUrl(bytes, mimeType) }
            }
            val record = host.client.addAttachment(bytes = bytes, mimeType = mimeType, name = name, thumb = thumb)
            editDraft { it.copy(attachments = it.attachments + record) }
            null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Failed to upload attachment")
        }

    fun removeAttachment(id: String) {
        editDraft { it.copy(attachments = it.attachments.filterNot { a -> a.id == id }) }
        // The host keeps a record until it is sent or removed.
        scope.launch { runCatching { host.client.removeAttachment(id) } }
    }

    /** Drops restored attachments whose records the host no longer holds, which would fail the message. */
    private suspend fun checkRestoredAttachments() {
        if (attachmentsChecked) return
        attachmentsChecked = true
        val ids = _state.value.attachments.map { it.id }
        if (ids.isEmpty()) return
        val held = try {
            host.client.heldAttachments(ids).toSet()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            // A host without the call refuses a missing one when the message is sent.
            return
        }
        val gone = _state.value.attachments.filter { it.id in ids && it.id !in held }
        if (gone.isEmpty()) return
        editDraft { cur -> cur.copy(attachments = cur.attachments.filterNot { a -> gone.any { it.id == a.id } }) }
        host.app?.showToast(
            KettuStrings.tf("The computer no longer has %@. Add it again to send it.", gone.joinToString(", ") { it.name }),
        )
    }

    fun setReplyInstead(on: Boolean) {
        _state.update { it.copy(replyInsteadMode = on) }
    }

    fun setActiveRequestIndex(index: Int) {
        _state.update { it.copy(activeRequestIndex = index.coerceAtLeast(0)) }
    }

    fun toggleFind(open: Boolean) {
        _state.update { it.copy(findOpen = open, findQuery = if (open) it.findQuery else "") }
    }

    fun updateFindQuery(query: String) {
        _state.update { it.copy(findQuery = query) }
    }

    /** Whether the session's active agent supports steering messages into a running turn. */
    val supportsSteering: Boolean
        get() {
            val agentId = _state.value.sessionView?.agentId ?: _state.value.summary?.agentId ?: return false
            return host.state.value.agents.firstOrNull { it.id == agentId }?.capabilities?.steering == true
        }

    /** Sends the current draft, honoring [runningMode] when a turn is already running. */
    fun send(runningMode: RunningSendMode) {
        val effective = runningMode.effectiveMode(supportsSteering = supportsSteering)
        send(steerNow = effective == RunningSendMode.STEER)
    }

    /**
     * Sends a suggested next message immediately (e.g. from the long-press "Send now" menu)
     * without overwriting any draft, holding the suggestion optimistically until the RPC settles
     * and restoring it cleanly if the send fails.
     */
    fun sendSuggestion(rawSuggestion: String, runningMode: RunningSendMode = RunningSendMode.QUEUE) {
        val text = PromptSuggestion.acceptedText(rawSuggestion) ?: return
        val cur = _state.value
        val content = listOf<UserContent>(UserContent.Text(text))
        val sentAt = nowMs()
        val message = UnsentMessage(
            text = text,
            content = content,
            createdAt = sentAt,
        )
        if (!host.isOnline) {
            editDraft { it.copy(unsent = it.unsent + message) }
            return
        }
        val hold = promptSuggestion.beginSend()
        val shouldQueue = cur.shouldQueueDelivery
        val steerNow = cur.isRunning &&
            runningMode.effectiveMode(supportsSteering = supportsSteering) == RunningSendMode.STEER
        val optimisticEntry = if (!shouldQueue) {
            val thread = _state.value.thread
            val created = optimistic.beginSend(
                content = content,
                thread = thread,
                sentAtMs = sentAt,
            )
            if (thread != null) {
                _state.update { syncSuggestion(it.withThread(thread)) }
            } else {
                _state.update { syncSuggestion(it) }
            }
            created
        } else {
            _state.update { syncSuggestion(it) }
            null
        }
        sending += 1
        scope.launch {
            var succeeded = false
            try {
                if (shouldQueue) {
                    val queuedId = host.client.queue(ref.sessionId, content)
                    if (steerNow && queuedId != null) {
                        runCatching { host.client.steer(ref.sessionId, queuedId) }
                            .onFailure { host.reportActionError(it.message) }
                    }
                } else {
                    host.client.prompt(ref.sessionId, content)
                }
                succeeded = true
            } catch (e: Throwable) {
                if (optimisticEntry != null) {
                    val currentThread = _state.value.thread
                    val stillPending = optimistic.cancel(optimisticEntry.id, currentThread)
                    if (stillPending && currentThread != null) {
                        _state.update { it.withThread(currentThread) }
                    }
                }
                val errText = e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Not sent yet")
                host.reportActionError(errText)
                if (e is CancellationException) throw e
            } finally {
                sending -= 1
                promptSuggestion.endSend(hold, succeeded = succeeded)
                _state.update { syncSuggestion(it) }
            }
        }
    }

    /**
     * 发送输入框当前内容：支持切换 Agent、运行中排队/插话、立即发送以及离线暂存。
     * 在线立即发送时马上在对话流末尾插入乐观 `.User` 气泡（前缀 `optimistic:`），
     * 主机真实回声抵达后原位无感替换；若发送 RPC 失败则立刻撤回该气泡，输入框为空时恢复原草稿并展示错误提示。
     */
    fun send(steerNow: Boolean = false) {
        val cur = _state.value
        if (!cur.hasDraftPayload || cur.uploading > 0) return

        // Regular sessions: route messages starting with `@<handle>` directly to the matching Bot.
        val isBotSession = cur.sessionView?.origin == SessionOrigin.BOT_MAIN ||
            cur.summary?.isBotMain == true ||
            cur.sessionView?.bot?.role == BotSessionRef.Role.MAIN ||
            cur.summary?.isBotWork == true
        val leadingBotHandoff = if (!isBotSession) {
            matchLeadingBotHandoff(
                text = cur.draft,
                bots = host.state.value.bots,
                requireDelimiter = false,
            )
        } else {
            null
        }
        if (leadingBotHandoff != null) {
            sendLeadingBotHandoff(cur, leadingBotHandoff.bot, leadingBotHandoff.body)
            return
        }

        val savedDraft = cur.draft
        val savedPasted = cur.pasted
        val savedAttachments = cur.attachments
        val savedAnnotations = cur.annotations
        val savedPendingFiles = cur.pendingFiles
        val savedPluginMentions = cur.pendingPluginMentions
        val savedPages = cur.pendingPages
        val text = buildPromptText(composedBody(cur), cur.annotations)
        val content = buildList {
            if (text.isNotEmpty()) add(UserContent.Text(text))
            cur.attachments.forEach { add(UserContent.Ref(ContentRef.AttachmentRef(it))) }
            cur.pendingFiles.forEach { filePath ->
                add(UserContent.Ref(ContentRef.Link(uri = filePath, name = filePath.substringAfterLast('/'))))
            }
            cur.pendingPluginMentions.forEach { mention ->
                add(UserContent.Ref(ContentRef.Plugin(mention)))
            }
            cur.pendingPages.forEach { page ->
                add(UserContent.Ref(page))
            }
        }
        val sentAt = nowMs()
        val message = UnsentMessage(
            text = text,
            content = content,
            createdAt = sentAt,
            switchAgentId = cur.pendingSwitchAgentId,
            switchOptions = cur.pendingSwitchOptions,
            switchProvider = (cur.pendingSwitchProvider as? SessionProviderArg.Provider)?.view,
            switchProviderOfficial = cur.pendingSwitchProvider is SessionProviderArg.Official,
            summarize = cur.summarizeBeforeSwitch,
        )
        val online = host.isOnline
        val shouldQueue = cur.shouldQueueDelivery
        val immediatePrompt = online && message.switchAgentId == null && !shouldQueue
        val suggestionHold = if (online) promptSuggestion.beginSend() else null
        editDraft {
            syncSuggestion(
                it.copy(
                    draft = "",
                    pasted = emptyList(),
                    attachments = emptyList(),
                    attachmentErrors = emptyList(),
                    annotations = emptyList(),
                    pendingFiles = emptyList(),
                    pendingPluginMentions = emptyList(),
                    pendingPages = emptyList(),
                    replyInsteadMode = false,
                    pendingSwitchAgentId = null,
                    pendingSwitchOptions = emptyMap(),
                    pendingSwitchProvider = null,
                    providerSwitchNotice = null,
                    sentHistory = if (text.isEmpty()) it.sentHistory else (listOf(text) + it.sentHistory).distinct().take(40),
                    unsent = if (online) it.unsent else it.unsent + message,
                ),
            )
        }
        if (!online) return

        // 在线立即发送普通消息时，马上在当前会话线程末尾插入乐观用户气泡，降低发送体感延迟
        val optimisticEntry = if (immediatePrompt) {
            val thread = _state.value.thread
            val created = optimistic.beginSend(
                content = content,
                thread = thread,
                sentAtMs = sentAt,
            )
            if (thread != null) {
                _state.update { it.withThread(thread) }
            }
            created
        } else {
            null
        }

        sending += 1
        scope.launch {
            var succeeded = false
            try {
                val switchTo = message.switchAgentId
                if (switchTo != null) {
                    host.client.switchAgent(
                        sessionId = ref.sessionId,
                        agentId = switchTo,
                        content = content,
                        options = message.switchOptions,
                        summarize = message.summarize,
                        provider = message.resolveSwitchProviderArg(),
                    )
                } else if (shouldQueue) {
                    val queuedId = host.client.queue(ref.sessionId, content)
                    if (steerNow && cur.isRunning && queuedId != null) {
                        // 消息已排入队列，仅插话失败时留在队列中并提示错误
                        runCatching { host.client.steer(ref.sessionId, queuedId) }
                            .onFailure { host.reportActionError(it.message) }
                    }
                } else {
                    host.client.prompt(ref.sessionId, content)
                }
                succeeded = true
            } catch (e: Throwable) {
                if (optimisticEntry != null) {
                    val currentThread = _state.value.thread
                    val stillPending = optimistic.cancel(optimisticEntry.id, currentThread)
                    if (stillPending) {
                        if (currentThread != null) {
                            _state.update { it.withThread(currentThread) }
                        }
                        val errText = e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Not sent yet")
                        host.reportActionError(errText)
                        if (!_state.value.hasDraftPayload) {
                            // 输入框仍为空时自动恢复原草稿内容，方便用户直接重试或修改
                            editDraft {
                                it.copy(
                                    draft = savedDraft,
                                    pasted = savedPasted,
                                    attachments = savedAttachments,
                                    annotations = savedAnnotations,
                                    pendingFiles = savedPendingFiles,
                                    pendingPluginMentions = savedPluginMentions,
                                    pendingPages = savedPages,
                                )
                            }
                        } else {
                            // 用户已开始撰写新内容，不覆盖输入框，转入未发送列表供重试
                            keepUnsent(message, e)
                        }
                    }
                } else {
                    keepUnsent(message, e)
                }
                if (e is CancellationException) throw e
            } finally {
                sending -= 1
                if (suggestionHold != null) {
                    promptSuggestion.endSend(suggestionHold, succeeded = succeeded)
                    _state.update { syncSuggestion(it) }
                }
            }
        }
    }

    /**
     * Hands off a regular session message starting with `@<handle>` directly to [bot] via
     * `bots.handoff`, stripping the leading `@<handle>` prefix and restoring the draft on failure.
     */
    private fun sendLeadingBotHandoff(
        cur: SessionUiState,
        bot: sh.kettu.kit.model.BotView,
        strippedBody: String,
    ) {
        val bodyParts = (listOf(strippedBody.trim()) + cur.pasted.map { it.text })
            .filter { it.isNotEmpty() }
            .joinToString("\n\n")
        val withAnnotations = buildPromptText(bodyParts, cur.annotations)
        val handoffText = formatBotHandoffResources(withAnnotations, cur.pendingFiles)
        if (handoffText.isBlank()) return
        if (!host.isOnline) {
            host.reportActionError(KettuStrings.t("Computer is offline"))
            return
        }

        val savedDraft = cur.draft
        val savedPasted = cur.pasted
        val savedAttachments = cur.attachments
        val savedAnnotations = cur.annotations
        val savedPendingFiles = cur.pendingFiles
        val savedPluginMentions = cur.pendingPluginMentions
        val savedPages = cur.pendingPages
        val contextSummary = cur.sessionView?.title?.takeIf { it.isNotBlank() }
            ?: cur.summary?.title?.takeIf { it.isNotBlank() }
        val suggestionHold = promptSuggestion.beginSend()

        editDraft {
            syncSuggestion(
                it.copy(
                    draft = "",
                    pasted = emptyList(),
                    attachments = emptyList(),
                    attachmentErrors = emptyList(),
                    annotations = emptyList(),
                    pendingFiles = emptyList(),
                    pendingPluginMentions = emptyList(),
                    pendingPages = emptyList(),
                    replyInsteadMode = false,
                    sentHistory = if (savedDraft.isBlank()) {
                        it.sentHistory
                    } else {
                        (listOf(savedDraft.trim()) + it.sentHistory).distinct().take(40)
                    },
                ),
            )
        }

        sending += 1
        scope.launch {
            var succeeded = false
            try {
                host.handoffToBot(
                    botId = bot.id,
                    sessionId = ref.sessionId,
                    text = handoffText,
                    contextSummary = contextSummary,
                ).getOrThrow()
                succeeded = true
                host.app?.showToast(KettuStrings.tf("Handed off to %@ (@%@)", bot.name, bot.handle))
            } catch (e: Throwable) {
                if (e is CancellationException) throw e
                if (!_state.value.hasDraftPayload) {
                    editDraft {
                        it.copy(
                            draft = savedDraft,
                            pasted = savedPasted,
                            attachments = savedAttachments,
                            annotations = savedAnnotations,
                            pendingFiles = savedPendingFiles,
                            pendingPluginMentions = savedPluginMentions,
                            pendingPages = savedPages,
                        )
                    }
                }
                val errText = e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Failed to hand off to Bot")
                host.reportActionError(errText)
            } finally {
                sending -= 1
                promptSuggestion.endSend(suggestionHold, succeeded = succeeded)
                _state.update { syncSuggestion(it) }
            }
        }
    }

    /** Sends a command such as `/compact` on its own, leaving the draft as it is. */
    fun sendCommand(text: String) {
        scope.launch {
            runCatching { host.client.prompt(ref.sessionId, listOf(UserContent.Text(text))) }
                .onFailure { host.reportActionError(it.message) }
        }
    }

    /** Sends again the messages held while the computer was away, oldest first. */
    fun flushOfflineOutbox() {
        if (!host.isOnline || flushing) return
        val held = _state.value.unsent.filter { it.failure == null }
        if (held.isEmpty()) return
        flushing = true
        val ids = held.map { it.id }.toSet()
        editDraft { it.copy(unsent = it.unsent.filterNot { m -> m.id in ids }) }
        scope.launch {
            try {
                for (message in held) resendKeeping(message)
            } finally {
                flushing = false
            }
        }
    }

    fun retryUnsent(id: String) {
        val message = _state.value.unsent.firstOrNull { it.id == id }?.copy(failure = null) ?: return
        if (!host.isOnline) {
            editDraft { it.copy(unsent = it.unsent.map { m -> if (m.id == id) message else m }) }
            return
        }
        editDraft { it.copy(unsent = it.unsent.filterNot { m -> m.id == id }) }
        sending += 1
        scope.launch {
            try {
                resendKeeping(message)
            } finally {
                sending -= 1
            }
        }
    }

    /** Puts an unsent message back into the composer, to change it before it goes. */
    fun editUnsent(id: String) {
        val message = _state.value.unsent.firstOrNull { it.id == id } ?: return
        val refs = message.content.mapNotNull { (it as? UserContent.Ref)?.ref }
        val records = refs.mapNotNull { (it as? ContentRef.AttachmentRef)?.attachment }
        val files = refs.mapNotNull { (it as? ContentRef.Link)?.uri }
        val plugins = refs.mapNotNull { (it as? ContentRef.Plugin)?.mention }
        val pages = refs.mapNotNull { it as? ContentRef.Page }
        editDraft { cur ->
            val restoresSwitch = cur.pendingSwitchAgentId == null && message.switchAgentId != null
            cur.copy(
                unsent = cur.unsent.filterNot { it.id == id },
                draft = when {
                    message.text.isEmpty() -> cur.draft
                    cur.draft.isEmpty() -> message.text
                    else -> message.text + "\n" + cur.draft
                },
                attachments = (records + cur.attachments).distinctBy { it.id },
                pendingFiles = (files + cur.pendingFiles).distinct(),
                pendingPluginMentions = (plugins + cur.pendingPluginMentions).distinctBy {
                    Triple(it.pluginId, it.source, it.item)
                },
                pendingPages = (pages + cur.pendingPages).distinctBy { it.tabId },
                pendingSwitchAgentId = if (restoresSwitch) message.switchAgentId else cur.pendingSwitchAgentId,
                pendingSwitchOptions = if (restoresSwitch) message.switchOptions else cur.pendingSwitchOptions,
                summarizeBeforeSwitch = if (restoresSwitch) message.summarize else cur.summarizeBeforeSwitch,
            )
        }
    }

    fun removeUnsent(id: String) {
        val message = _state.value.unsent.firstOrNull { it.id == id } ?: return
        editDraft { it.copy(unsent = it.unsent.filterNot { m -> m.id == id }) }
        val records = message.content.mapNotNull {
            ((it as? UserContent.Ref)?.ref as? ContentRef.AttachmentRef)?.attachment?.id
        }
        // The host keeps a record until it is sent or removed.
        if (records.isNotEmpty()) {
            scope.launch { records.forEach { runCatching { host.client.removeAttachment(it) } } }
        }
    }

    /**
     * Sends an unsent message through the queue, which sends at once when no turn runs and keeps
     * the order; one that does not go back on the list.
     */
    private suspend fun resendKeeping(message: UnsentMessage) {
        try {
            val switchTo = message.switchAgentId
            if (switchTo != null) {
                host.client.switchAgent(
                    sessionId = ref.sessionId,
                    agentId = switchTo,
                    content = message.content,
                    options = message.switchOptions,
                    summarize = message.summarize,
                    provider = message.resolveSwitchProviderArg(),
                )
            } else {
                host.client.queue(ref.sessionId, message.content)
            }
        } catch (e: Throwable) {
            keepUnsent(message, e)
            if (e is CancellationException) throw e
        }
    }

    /** Keeps a message that did not go: held when it never left the device, else with why. */
    private fun keepUnsent(message: UnsentMessage, error: Throwable) {
        val code = (error as? HostRpcException)?.code
        val failure = when (code) {
            "offline" -> null
            "host_restarted" -> KettuStrings.t("Connection dropped before this computer responded")
            else -> error.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Not sent yet")
        }
        val kept = message.copy(failure = failure)
        editDraft { cur -> cur.copy(unsent = (cur.unsent.filterNot { it.id == kept.id } + kept).sortedBy { it.createdAt }) }
    }

    fun stopTurn() {
        scope.launch {
            runCatching { host.client.cancel(ref.sessionId) }
                .onFailure { host.reportActionError(it.message) }
        }
    }

    fun retryTurn() {
        if (!host.isOnline) {
            host.reportActionError(KettuStrings.t("Host is offline"))
            return
        }
        val cur = _state.value
        if (cur.retryingTurn || cur.resumingTurn) return
        _state.update { it.copy(retryingTurn = true) }
        scope.launch {
            try {
                host.client.retry(ref.sessionId)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                host.reportActionError(e.message)
            } finally {
                _state.update { it.copy(retryingTurn = false) }
            }
        }
    }

    /**
     * Continues a turn cut short by agent exit or post-update restart block by queuing
     * the localized Continue prompt, matching Desktop (`CutTurnEnd` / `UpdateResumeBlockedNotice`)
     * and iOS (`SessionModel.resume`).
     */
    fun resumeTurn() {
        if (!host.isOnline) {
            host.reportActionError(KettuStrings.t("Host is offline"))
            return
        }
        val cur = _state.value
        if (cur.retryingTurn || cur.resumingTurn) return
        _state.update { it.copy(resumingTurn = true) }
        scope.launch {
            try {
                host.client.queue(ref.sessionId, listOf(UserContent.Text(KettuStrings.t("Continue"))))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                host.reportActionError(e.message)
            } finally {
                _state.update { it.copy(resumingTurn = false) }
            }
        }
    }

    /**
     * Rewinds the session to before [entryId], sending the current composer draft to the host for
     * Put back and prepending the rewound message content above what the composer held.
     */
    fun editFromMessage(entryId: String) {
        if (!host.isOnline) {
            host.reportActionError(KettuStrings.t("Host is offline"))
            return
        }
        val cur = _state.value
        if (cur.rewinding || cur.puttingBack) return
        val draftSnapshot = buildDraftContent(cur)
        _state.update { it.copy(rewinding = true) }
        scope.launch {
            try {
                val content = host.client.rewind(ref.sessionId, entryId, draftSnapshot)
                val payload = extractContentDraftPayload(content)
                editDraft { latest ->
                    val mergedDraft = when {
                        payload.text.isEmpty() -> latest.draft
                        latest.draft.isBlank() -> payload.text
                        else -> "${payload.text}\n\n${latest.draft}"
                    }
                    latest.copy(
                        draft = mergedDraft,
                        attachments = (payload.attachments + latest.attachments).distinctBy { it.id },
                        pendingFiles = (payload.links + latest.pendingFiles).distinct(),
                        pendingPluginMentions = (payload.pluginMentions + latest.pendingPluginMentions).distinctBy {
                            Triple(it.pluginId, it.source, it.item)
                        },
                        pendingPages = (payload.pages + latest.pendingPages).distinctBy { it.tabId },
                        replyInsteadMode = false,
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                val reason = e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Something went wrong")
                host.reportActionError(KettuStrings.tf("Could not edit from here: %@", reason))
            } finally {
                _state.update { it.copy(rewinding = false) }
            }
        }
    }

    /** Restores turns set aside by Edit from here and restores the composer draft saved before it. */
    fun putBackRewound() {
        if (!host.isOnline) {
            host.reportActionError(KettuStrings.t("Host is offline"))
            return
        }
        val cur = _state.value
        if (cur.puttingBack || cur.rewinding) return
        _state.update { it.copy(puttingBack = true) }
        scope.launch {
            try {
                val draft = host.client.putBack(ref.sessionId)
                val payload = extractContentDraftPayload(draft)
                editDraft { latest ->
                    latest.copy(
                        draft = payload.text,
                        pasted = emptyList(),
                        annotations = emptyList(),
                        attachments = payload.attachments,
                        pendingFiles = payload.links,
                        pendingPluginMentions = payload.pluginMentions,
                        pendingPages = payload.pages,
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                val reason = e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Something went wrong")
                host.reportActionError(KettuStrings.tf("Could not put back: %@", reason))
            } finally {
                _state.update { it.copy(puttingBack = false) }
            }
        }
    }

    fun setConfigOption(optionId: String, value: ConfigValue) {
        val agentId = _state.value.sessionView?.agentId ?: _state.value.summary?.agentId
        val agentEntry = agentId?.let { id ->
            host.state.value.agentOptions.firstOrNull { it.agentId == id }
        }
        val agentLevels = agentEntry?.levels.orEmpty()
        val agentNoLevels = agentEntry?.noLevels.orEmpty()
        _state.update { cur ->
            val nextPending = applyConfigOptionPick(
                picks = cur.pendingConfigPicks,
                options = cur.configOptions,
                levels = agentLevels,
                noLevels = agentNoLevels,
                optionId = optionId,
                value = value,
            )
            cur.copy(
                pendingConfigPicks = nextPending,
                pendingAgentLevels = agentLevels,
                pendingAgentNoLevels = agentNoLevels,
            )
        }
        scope.launch {
            configOptionMutex.withLock {
                runCatching {
                    host.client.setConfigOption(ref.sessionId, optionId, value)
                    val snap = host.client.snapshot(ref.sessionId)
                    val next = runOffMain(Dispatchers.Default) { ThreadState.fromSnapshot(snap) }
                    val nextConfig = next.session.config
                    val isModelSwitch = nextConfig.any {
                        it.id == optionId && it.category == ConfigOption.Category.MODEL && !it.isBoolean
                    }
                    fun prunePending(curPending: Map<String, ConfigValue>): Map<String, ConfigValue> =
                        curPending.filter { (key, pendingVal) ->
                            if (key == optionId && pendingVal == value) return@filter false
                            val updatedOpt = nextConfig.firstOrNull { it.id == key }
                            if (updatedOpt != null && updatedOpt.value == pendingVal) return@filter false
                            if (isModelSwitch && updatedOpt == null) return@filter false
                            true
                        }

                    val curThread = _state.value.thread
                    val canAdoptSnapshot = !awaitingSnapshot &&
                        (!hasLiveThread || curThread == null || next.seq >= curThread.seq)
                    if (!canAdoptSnapshot) {
                        _state.update { cur -> cur.copy(pendingConfigPicks = prunePending(cur.pendingConfigPicks)) }
                    } else {
                        if (threadFromHost && curThread != null) {
                            next.preserveOlderPrefixFrom(curThread)
                        }
                        val queued = pendingPatches.toList()
                        discardPendingPatches()
                        var needsResync = false
                        if (queued.isNotEmpty()) {
                            val replay = runCatching {
                                next.apply(
                                    queued.sortedWith(compareBy<PatchBatch>({ it.first }, { it.seq })),
                                    after = snap.seq,
                                    partial = snap.older != null || next.older != null,
                                )
                            }
                            if (replay.isFailure) {
                                needsResync = true
                            }
                        }
                        snapshotGeneration += 1L
                        hasLiveThread = true
                        threadFromHost = true
                        optimistic.onSnapshotLoaded(next, host.ownDeviceId)
                        toolTimes.observe(next, nowMs())
                        _state.update { cur ->
                            syncSuggestion(
                                cur.withThread(next).copy(
                                    summary = host.sessionSummary(ref.sessionId) ?: cur.summary,
                                    pendingConfigPicks = prunePending(cur.pendingConfigPicks),
                                ),
                            )
                        }
                        host.cacheThread(next)
                        if (needsResync && (openOnScreen || watching)) {
                            reloadSnapshot(invalidateLiveOnFailure = true)
                        }
                    }
                }.onFailure { err ->
                    _state.update { cur ->
                        val nextPending = if (cur.pendingConfigPicks[optionId] == value) {
                            cur.pendingConfigPicks - optionId
                        } else {
                            cur.pendingConfigPicks
                        }
                        cur.copy(pendingConfigPicks = nextPending)
                    }
                    host.reportActionError(err.message)
                }
            }
        }
    }

    fun stageAgentSwitch(agentId: String) {
        val cleaned = agentId.trim()
        if (cleaned.isEmpty()) return
        val currentSessionAgentId = _state.value.sessionView?.agentId ?: _state.value.summary?.agentId
        if (cleaned == currentSessionAgentId) {
            cancelAgentSwitch()
            return
        }
        val cachedOptions = host.state.value.agentOptions
        val seeded = seedPendingSwitchOptions(cleaned, cachedOptions)
        editDraft { cur ->
            if (cur.pendingSwitchAgentId == cleaned) {
                cur
            } else {
                cur.copy(
                    pendingSwitchAgentId = cleaned,
                    pendingSwitchOptions = seeded,
                )
            }
        }
        if (cachedOptions.none { it.agentId == cleaned } && host.isOnline) {
            scope.launch {
                host.refreshAgentOptions().onSuccess { loaded ->
                    val latestSeeded = seedPendingSwitchOptions(cleaned, loaded)
                    if (latestSeeded.isEmpty()) return@onSuccess
                    editDraft { cur ->
                        if (cur.pendingSwitchAgentId == cleaned && cur.pendingSwitchOptions.isEmpty()) {
                            cur.copy(pendingSwitchOptions = latestSeeded)
                        } else {
                            cur
                        }
                    }
                }
            }
        }
    }

    /**
     * Stages a model, effort, speed, or mode override for the pending target agent without mutating
     * the active session's current agent configuration.
     */
    fun setPendingSwitchOption(optionId: String, value: ConfigValue) {
        val targetId = _state.value.pendingSwitchAgentId?.takeIf { it.isNotBlank() } ?: return
        val entry = host.state.value.agentOptions.firstOrNull { it.agentId == targetId }
        editDraft { cur ->
            if (cur.pendingSwitchAgentId != targetId) return@editDraft cur
            val next = if (entry != null) {
                applyConfigOptionPick(
                    picks = cur.pendingSwitchOptions,
                    options = entry.startConfig(cur.pendingSwitchOptions),
                    levels = entry.levels.orEmpty(),
                    optionId = optionId,
                    value = value,
                    noLevels = entry.noLevels.orEmpty(),
                )
            } else {
                LinkedHashMap(cur.pendingSwitchOptions).apply { put(optionId, value) }
            }
            cur.copy(pendingSwitchOptions = next)
        }
    }

    fun cancelAgentSwitch() {
        editDraft {
            it.copy(
                pendingSwitchAgentId = null,
                pendingSwitchOptions = emptyMap(),
                pendingSwitchProvider = null,
                providerSwitchNotice = null,
            )
        }
    }

    private var providerSwitchToken: Long = 0L

    /** Applies a picked custom provider or official model in this session, following desktop policy. */
    fun selectProvider(selection: ModelPickerProviderSelection) {
        val cur = _state.value
        val currentAgentId = cur.sessionView?.agentId ?: cur.summary?.agentId ?: return
        val nextView = selection.provider?.let { prov ->
            SessionProviderView(
                providerId = prov.id,
                model = selection.modelId,
                protocol = selection.protocol,
            )
        }

        // When staging a switch to another agent, keep provider staged on that switch.
        val stagedAgent = cur.pendingSwitchAgentId
        if (stagedAgent != null && stagedAgent != currentAgentId) {
            val nextArg = if (nextView != null) SessionProviderArg.Provider(nextView) else SessionProviderArg.Official
            editDraft { state ->
                val nextOpts = if (nextView == null) {
                    val modelOptId = host.state.value.agentOptions
                        .firstOrNull { it.agentId == stagedAgent }
                        ?.config
                        ?.firstOrNull { it.category == ConfigOption.Category.MODEL }
                        ?.id
                    if (modelOptId != null) {
                        state.pendingSwitchOptions + (modelOptId to ConfigValue.Text(selection.modelId))
                    } else {
                        state.pendingSwitchOptions
                    }
                } else {
                    state.pendingSwitchOptions
                }
                state.copy(
                    pendingSwitchProvider = nextArg,
                    pendingSwitchOptions = nextOpts,
                )
            }
            return
        }

        val currentBase = cur.baseProvider
        val currentBaseRecord = currentBase?.let { host.providerById(it.providerId) }
        val currentTarget: SessionProviderTarget = if (currentBase != null) {
            SessionProviderTarget.Provider(
                providerId = currentBase.providerId,
                protocol = AgentProviderRouting.resolveProtocol(currentAgentId, currentBase, currentBaseRecord),
                model = currentBase.model,
            )
        } else {
            SessionProviderTarget.Official
        }
        val nextTarget: SessionProviderTarget = if (nextView != null) {
            SessionProviderTarget.Provider(
                providerId = nextView.providerId,
                protocol = nextView.protocol ?: AgentProviderRouting.resolveProtocol(
                    currentAgentId,
                    nextView,
                    selection.provider,
                ),
                model = nextView.model,
            )
        } else {
            SessionProviderTarget.Official
        }
        val mode = AgentProviderRouting.classifySwitch(
            agentId = currentAgentId,
            hasTurns = cur.hasTurns,
            current = currentTarget,
            next = nextTarget,
        )
        val decision = AgentProviderRouting.decideSelection(
            turnBusy = cur.isRunning,
            sessionProvider = currentBase,
            nextProvider = nextView,
            mode = mode,
        )

        val agentCfg = host.agentProviderConfig(currentAgentId)
        if (selection.provider != null) {
            if (agentCfg.bindings.any { it.providerId == selection.provider.id }) {
                host.rememberAgentModelSelection(
                    currentAgentId,
                    AgentDefaultProviderChoice.provider(selection.provider.id, selection.modelId),
                )
            }
        } else if (agentCfg.defaultSelection?.isProvider == true || agentCfg.bindings.isNotEmpty()) {
            host.rememberAgentModelSelection(
                currentAgentId,
                AgentDefaultProviderChoice.official(selection.modelId),
            )
        }

        val modelOpt = cur.sessionView?.config?.firstOrNull { it.category == ConfigOption.Category.MODEL }
        val modelOptionId = modelOpt?.id
        val previousModelValue = (modelOpt?.value as? ConfigValue.Text)?.value.orEmpty()

        when (decision) {
            is ProviderSelectionDecision.BlockHandoff -> {
                host.reportActionError(
                    KettuStrings.t("Wait for the current turn to finish before switching to official login."),
                )
                return
            }
            is ProviderSelectionDecision.StageHandoff -> {
                val nextArg = if (nextView != null) SessionProviderArg.Provider(nextView) else SessionProviderArg.Official
                val handoffOpts = if (nextView == null && modelOptionId != null) {
                    mapOf(modelOptionId to ConfigValue.Text(selection.modelId))
                } else {
                    emptyMap()
                }
                val notice = SessionProviderNotice(
                    target = nextTarget,
                    targetProviderName = selection.provider?.name ?: KettuStrings.t("Official"),
                    targetModelName = selection.modelName,
                    mode = SessionProviderNotice.Mode.HANDOFF,
                    previousProvider = currentBase,
                    previousModelValue = previousModelValue,
                )
                editDraft { state ->
                    state.copy(
                        pendingSwitchAgentId = currentAgentId,
                        pendingSwitchProvider = nextArg,
                        pendingSwitchOptions = handoffOpts,
                        providerSwitchNotice = notice,
                    )
                }
                return
            }
            ProviderSelectionDecision.CancelPending,
            is ProviderSelectionDecision.QueueProvider,
            ProviderSelectionDecision.ApplyInPlace,
            ProviderSelectionDecision.ApplySameProtocol,
            -> {
                val sameProtocol = when (decision) {
                    is ProviderSelectionDecision.QueueProvider -> decision.sameProtocol
                    ProviderSelectionDecision.ApplySameProtocol -> true
                    else -> false
                }
                val notice = if (decision == ProviderSelectionDecision.ApplySameProtocol && cur.hasTurns) {
                    SessionProviderNotice(
                        target = nextTarget,
                        targetProviderName = selection.provider?.name ?: KettuStrings.t("Official"),
                        targetModelName = selection.modelName,
                        mode = SessionProviderNotice.Mode.SAME_PROTOCOL,
                        previousProvider = currentBase,
                        previousModelValue = previousModelValue,
                    )
                } else {
                    null
                }
                providerSwitchToken += 1L
                val token = providerSwitchToken
                _state.update { state ->
                    val clearedSwitch = if (state.pendingSwitchAgentId == currentAgentId) {
                        state.copy(
                            pendingSwitchAgentId = null,
                            pendingSwitchProvider = null,
                            pendingSwitchOptions = emptyMap(),
                        )
                    } else {
                        state
                    }
                    val nextPicks = if (nextView == null && modelOptionId != null) {
                        clearedSwitch.pendingConfigPicks + (modelOptionId to ConfigValue.Text(selection.modelId))
                    } else {
                        clearedSwitch.pendingConfigPicks
                    }
                    clearedSwitch.copy(
                        hasOptimisticProvider = true,
                        optimisticProvider = nextView,
                        providerSwitchNotice = notice,
                        pendingConfigPicks = nextPicks,
                    )
                }

                scope.launch {
                    try {
                        host.client.setSessionProvider(
                            sessionId = ref.sessionId,
                            provider = nextView,
                            sameProtocol = sameProtocol,
                        )
                        if (nextView == null && modelOptionId != null) {
                            runCatching {
                                host.client.setConfigOption(
                                    ref.sessionId,
                                    modelOptionId,
                                    ConfigValue.Text(selection.modelId),
                                )
                            }
                        }
                        runCatching {
                            reloadSnapshot(invalidateLiveOnFailure = false)
                        }
                        if (providerSwitchToken == token) {
                            _state.update { it.copy(hasOptimisticProvider = false, optimisticProvider = null) }
                        }
                    } catch (err: Throwable) {
                        if (providerSwitchToken == token) {
                            _state.update { state ->
                                val revertedPicks = if (nextView == null && modelOptionId != null &&
                                    state.pendingConfigPicks[modelOptionId] == ConfigValue.Text(selection.modelId)
                                ) {
                                    state.pendingConfigPicks - modelOptionId
                                } else {
                                    state.pendingConfigPicks
                                }
                                state.copy(
                                    hasOptimisticProvider = false,
                                    optimisticProvider = null,
                                    providerSwitchNotice = null,
                                    pendingConfigPicks = revertedPicks,
                                )
                            }
                        }
                        host.reportActionError(err.message)
                    }
                }
            }
        }
    }

    fun undoProviderSwitch() {
        val notice = _state.value.providerSwitchNotice ?: run {
            cancelAgentSwitch()
            return
        }
        if (notice.mode == SessionProviderNotice.Mode.HANDOFF) {
            cancelAgentSwitch()
            return
        }
        _state.update { it.copy(providerSwitchNotice = null) }
        val prev = notice.previousProvider
        val providerRecord = prev?.let { host.providerById(it.providerId) }
        val prevModelId = prev?.model ?: notice.previousModelValue
        val prevModelName = if (prev != null) {
            AgentProviderRouting.displayModelName(
                prev.model,
                providerRecord?.models?.firstOrNull { it.id == prev.model }?.name,
            )
        } else {
            _state.value.sessionView?.config
                ?.firstOrNull { it.category == ConfigOption.Category.MODEL }
                ?.choices
                ?.firstOrNull { it.value == prevModelId }
                ?.name
                ?: prevModelId
        }
        selectProvider(
            ModelPickerProviderSelection(
                provider = providerRecord,
                protocol = prev?.protocol,
                modelId = prevModelId,
                modelName = prevModelName,
            ),
        )
    }

    fun setSummarizeBeforeSwitch(on: Boolean) {
        editDraft { it.copy(summarizeBeforeSwitch = on) }
    }

    fun unqueuePrompt(id: String) {
        scope.launch {
            runCatching { host.client.unqueue(ref.sessionId, id) }
                .onFailure { host.reportActionError(it.message) }
        }
    }

    /** Removes a queued prompt and cleans up any uploaded attachments carried by it. */
    fun removeQueuedPrompt(prompt: QueuedPrompt) {
        scope.launch {
            runCatching { host.client.unqueue(ref.sessionId, prompt.id) }
                .onSuccess {
                    val attachmentIds = prompt.extractDraftPayload().attachments.map { it.id }
                    attachmentIds.forEach { attachmentId ->
                        runCatching { host.client.removeAttachment(attachmentId) }
                    }
                }
                .onFailure { host.reportActionError(it.message) }
        }
    }

    /**
     * Moves a queued prompt back into the composer for editing.
     * Unqueues on the host first so a failed RPC never duplicates the item into the draft.
     */
    fun editQueuedPrompt(prompt: QueuedPrompt) {
        scope.launch {
            runCatching { host.client.unqueue(ref.sessionId, prompt.id) }
                .onSuccess {
                    val payload = prompt.extractDraftPayload()
                    editDraft { cur ->
                        cur.copy(
                            draft = when {
                                payload.text.isEmpty() -> cur.draft
                                cur.draft.isEmpty() -> payload.text
                                else -> payload.text + "\n" + cur.draft
                            },
                            attachments = (payload.attachments + cur.attachments).distinctBy { it.id },
                            pendingFiles = (payload.links + cur.pendingFiles).distinct(),
                            pendingPluginMentions = (payload.pluginMentions + cur.pendingPluginMentions).distinctBy {
                                Triple(it.pluginId, it.source, it.item)
                            },
                            pendingPages = (payload.pages + cur.pendingPages).distinctBy { it.tabId },
                        )
                    }
                }
                .onFailure { host.reportActionError(it.message) }
        }
    }

    /** Sends a queued prompt immediately, ignoring duplicate taps while an RPC is in flight. */
    fun sendQueuedNow(id: String) {
        if (_state.value.sendingQueuedPromptId != null) return
        _state.update { it.copy(sendingQueuedPromptId = id) }
        scope.launch {
            try {
                runCatching { host.client.sendNow(ref.sessionId, id) }
                    .onFailure { host.reportActionError(it.message) }
            } finally {
                _state.update { cur ->
                    if (cur.sendingQueuedPromptId == id) cur.copy(sendingQueuedPromptId = null) else cur
                }
            }
        }
    }

    /** Resumes a paused session queue on the host. */
    fun resumeQueue() {
        scope.launch {
            runCatching { host.client.resumeQueue(ref.sessionId) }
                .onFailure { host.reportActionError(it.message) }
        }
    }

    /**
     * Answers one of the session's requests as its card says: the card hides at once and comes
     * back, with why on it, if the answer fails. [onAnswered] runs once the computer took it.
     */
    fun answerRequest(
        request: ThreadRequest,
        decision: String,
        payload: Map<String, Any?> = emptyMap(),
        fallbackOnRestricted: (suspend () -> Any?)? = null,
        onRestrictedFailure: (() -> Unit)? = null,
        onAnswered: () -> Unit = {},
    ) {
        host.answers.answer(
            sessionId = ref.sessionId,
            request = request,
            decision = decision,
            payload = payload,
            fallbackOnRestricted = fallbackOnRestricted,
            onRestrictedFailure = onRestrictedFailure,
        ) { result ->
            if (result is WorkflowSuggestion) {
                _state.update { cur ->
                    cur.copy(suggestions = cur.suggestions.filterNot { it.id == result.id } + result)
                }
            }
            onAnswered()
        }
    }

    /** What the session's requests look like after the answers given on this device. */
    internal fun applyAnswers(answers: SessionAnswers) {
        _state.update { it.copy(answers = answers) }
    }

    /** 在会话终端中执行回复中的 Shell 命令条。 */
    fun runShellCommand(command: String, notifyAgent: Boolean) {
        scope.launch {
            runCatching {
                host.client.runCommand(ref.sessionId, command, notifyAgent)
                host.app?.showToast(KettuStrings.t("Running in terminal"))
            }.onFailure { host.reportActionError(it.message) }
        }
    }

    /** 发送侧聊（/btw）提问。 */
    fun askSideChat(question: String, quote: String? = null, agentId: String? = null) {
        if (question.isBlank()) return
        scope.launch {
            runCatching {
                host.client.sideAsk(ref.sessionId, question, quote = quote, agentId = agentId)
                reloadSnapshot()
            }.onFailure { host.reportActionError(it.message) }
        }
    }

    fun stopSideChat() {
        scope.launch {
            runCatching { host.client.sideStop(ref.sessionId) }
        }
    }

    fun clearSideChat() {
        scope.launch {
            runCatching {
                host.client.sideClear(ref.sessionId)
                reloadSnapshot()
            }
        }
    }

    /** Applies updated library MCP servers immediately so the next turn attaches with them. */
    suspend fun applySessionMcp(): Result<Unit> = runCatching {
        host.client.applySessionMcp(ref.sessionId)
    }.onFailure { err ->
        if (err is CancellationException) throw err
    }

    /** Undoes a completed `mcp_change` switch entry unless a switched target changed since. */
    suspend fun undoMcpChange(entryId: String): Result<Unit> = runCatching {
        host.client.undoMcpChange(ref.sessionId, entryId)
    }.onFailure { err ->
        if (err is CancellationException) throw err
        host.reportActionError(failureWords(err, host.state.value.name))
    }

    private fun buildDraftContent(state: SessionUiState): List<UserContent> {
        val text = buildPromptText(composedBody(state), state.annotations)
        return buildList {
            if (text.isNotEmpty()) add(UserContent.Text(text))
            state.attachments.forEach { add(UserContent.Ref(ContentRef.AttachmentRef(it))) }
            state.pendingFiles.forEach { filePath ->
                add(UserContent.Ref(ContentRef.Link(uri = filePath, name = filePath.substringAfterLast('/'))))
            }
            state.pendingPluginMentions.forEach { mention ->
                add(UserContent.Ref(ContentRef.Plugin(mention)))
            }
            state.pendingPages.forEach { page ->
                add(UserContent.Ref(page))
            }
        }
    }

    /** The typed text with the long pastes after it. */
    private fun composedBody(state: SessionUiState): String =
        (listOf(state.draft.trim()) + state.pasted.map { it.text })
            .filter { it.isNotEmpty() }
            .joinToString("\n\n")

    private fun buildPromptText(body: String, annotations: List<ReplyAnnotation>): String {
        if (annotations.isEmpty()) return body
        val header = annotations.joinToString("\n\n") { a ->
            "> ${a.quote.replace("\n", "\n> ")}\n${a.note}"
        }
        return if (body.isBlank()) header else "$header\n\n$body"
    }
}

/** The composer as the device saved it; messages held in an earlier run wait for Retry, not sent unasked. */
private fun SessionUiState.restoring(saved: SessionDraft?): SessionUiState {
    if (saved == null) return this
    return copy(
        draft = saved.text,
        pasted = saved.pasted,
        annotations = saved.annotations,
        attachments = saved.attachments,
        pendingFiles = saved.files,
        pendingPages = saved.pages.map { it.toContentRef() },
        pendingSwitchAgentId = saved.switchAgentId,
        pendingSwitchOptions = saved.switchOptions,
        summarizeBeforeSwitch = saved.summarize,
        unsent = saved.unsent.map { if (it.failure == null) it.copy(failure = KettuStrings.t("Not sent yet")) else it },
    )
}
