package cn.sparkon.tutti.ui.newsession

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.composer.compactModeLabel
import cn.sparkon.tutti.ui.composer.formatModelAccessibilityLabel
import cn.sparkon.tutti.ui.composer.isFullAccessMode
import cn.sparkon.tutti.ui.composer.splitModelChoice
import sh.kettu.kit.model.ActiveSpeed
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.KettuCommand
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SlashCommand
import sh.kettu.kit.model.activeSpeed
import sh.kettu.kit.model.applyConfigOptionPick
import sh.kettu.kit.model.harnessOf
import sh.kettu.kit.model.mergedWithKettu
import sh.kettu.kit.model.orderStartOptionIds
import sh.kettu.kit.model.resolveCrossSpeedPick
import sh.kettu.kit.model.showing
import sh.kettu.kit.model.shownEffortLabel
import sh.kettu.kit.model.switches

/** Builds the canonical prepared-session key for a New Session target. */
internal fun newSessionStartKey(
    hostId: String?,
    agentId: String?,
    projectPath: String?,
): String? {
    if (hostId.isNullOrBlank() || agentId.isNullOrBlank()) return null
    return "$hostId\n$agentId\n${projectPath.orEmpty()}"
}

/**
 * Resolves the active New Session config options for [agentId]:
 * - Uses the live prepared session's config once it matches [expectedKey] and [agentId], so
 *   per-model options (such as Codex `service-tier` / `fast-mode` and model-specific effort stops)
 *   update immediately after model switches and host model-list refreshes.
 * - Falls back to cached [agentOptions] (`startConfig`) before the prepared session responds or
 *   when offline / talking to an older host without `sessions.prepare`.
 */
internal fun resolveNewSessionOptions(
    prepared: SessionSummary?,
    preparedForKey: String?,
    expectedKey: String?,
    agentId: String?,
    agentOptions: List<AgentOptions>,
    picks: Map<String, ConfigValue>,
): List<ConfigOption> {
    if (agentId.isNullOrBlank()) return emptyList()
    val known = agentOptions.firstOrNull { it.agentId == agentId }
    val liveConfig = if (
        expectedKey != null &&
        preparedForKey == expectedKey &&
        prepared != null &&
        prepared.agentId == agentId
    ) {
        prepared.prepared?.config?.takeIf { it.isNotEmpty() }
    } else {
        null
    }
    if (liveConfig != null) {
        return liveConfig.showing(
            picks = picks,
            levels = known?.levels.orEmpty(),
            noLevels = known?.noLevels.orEmpty(),
        )
    }
    return known?.startConfig(picks = picks).orEmpty()
}

/**
 * 解析新建会话当前可用的斜杠命令与 Skill 列表：
 * - Workflow 任务模式或未选定智能体时返回空列表；
 * - 仅当预热会话 [prepared] 与当前选中的电脑、项目及智能体（[expectedKey] / [preparedForKey] / [agentId]）
 *   精确匹配时，采用其 `prepared.commands`；
 * - 过滤掉依赖已有会话上下文的 `/btw`，并与主机的 [kettuCommands] 合并去重。
 */
internal fun resolveNewSessionSlashCommands(
    prepared: SessionSummary?,
    preparedForKey: String?,
    expectedKey: String?,
    agentId: String?,
    kettuCommands: List<KettuCommand>,
    isWorkflowMode: Boolean,
): List<SlashCommand> {
    if (isWorkflowMode || agentId.isNullOrBlank()) return emptyList()
    val agentCommands = if (
        expectedKey != null &&
        preparedForKey == expectedKey &&
        prepared != null &&
        prepared.agentId == agentId
    ) {
        prepared.prepared?.commands.orEmpty()
            .filterNot { it.name.removePrefix("/").equals("btw", ignoreCase = true) }
    } else {
        emptyList()
    }
    val filteredKettu = kettuCommands.filterNot {
        it.name.removePrefix("/").equals("btw", ignoreCase = true)
    }
    return agentCommands.mergedWithKettu(filteredKettu)
}

/**
 * Returns true when a Codex model sheet should explain why no speed / service-tier selector is
 * currently shown (online, finished loading/refreshing, has a selectable model, and the host
 * exposed neither a multi-tier speed select nor a boolean fast toggle).
 */
internal fun shouldShowCodexSpeedUnavailableNotice(
    agentId: String?,
    options: List<ConfigOption>,
    isOnline: Boolean,
    loadingOptions: Boolean,
): Boolean {
    if (agentId.isNullOrBlank() || !isOnline || loadingOptions) return false
    if (!harnessOf(agentId).equals("codex", ignoreCase = true)) return false
    val hasModel = options.any { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
    return hasModel && options.none { it.isSpeedOption }
}

/**
 * Places speed options directly after `thought_level` (or after `model` when no effort control is
 * present) so reasoning effort and speed tier always appear together as independent controls in
 * the New Session options sheet.
 */
internal fun orderNewSessionOptionsForSheet(options: List<ConfigOption>): List<ConfigOption> {
    val speedOptions = options.filter { it.isSpeedOption }
    if (speedOptions.isEmpty()) return options
    val speedIds = speedOptions.map { it.id }.toSet()
    val others = options.filterNot { it.id in speedIds }
    val anchorIdx = others.indexOfLast { it.category == ConfigOption.Category.THOUGHT_LEVEL }
        .takeIf { it >= 0 }
        ?: others.indexOfLast { it.category == ConfigOption.Category.MODEL }
    if (anchorIdx < 0) return options
    return buildList(options.size) {
        addAll(others.subList(0, anchorIdx + 1))
        addAll(speedOptions)
        addAll(others.subList(anchorIdx + 1, others.size))
    }
}

/** Presentation model for the standalone permission mode pill in New Session. */
internal data class NewSessionModePillState(
    val option: ConfigOption,
    val value: String,
    val rawLabel: String,
    val label: String,
    val dangerous: Boolean,
)

/** Presentation model for the model, speed tier, and reasoning effort pill in New Session. */
internal data class NewSessionModelPillState(
    val modelName: String,
    val activeSpeed: ActiveSpeed?,
    val effortLabel: String?,
    val ultracodeOn: Boolean,
    val accessibilityLabel: String,
)

/** Split permission mode and model/speed/effort pills resolved for the New Session composer. */
internal data class NewSessionComposerPillsState(
    val mode: NewSessionModePillState?,
    val model: NewSessionModelPillState?,
    val modelSheetOptions: List<ConfigOption>,
)

/**
 * Splits [options] into the standalone permission mode pill and the model/speed/effort pill,
 * matching the in-session composer tray rules and TalkBack accessibility labels.
 */
internal fun resolveNewSessionComposerPills(
    options: List<ConfigOption>,
    agentId: String?,
    agentName: String?,
    includeMode: Boolean = true,
): NewSessionComposerPillsState {
    if (options.isEmpty()) {
        return NewSessionComposerPillsState(
            mode = null,
            model = null,
            modelSheetOptions = emptyList(),
        )
    }

    val modeOption = options.firstOrNull { it.category == ConfigOption.Category.MODE && !it.isBoolean }
    val modePill = if (includeMode && modeOption != null) {
        val modeValue = (modeOption.value as? ConfigValue.Text)?.value.orEmpty()
        val rawLabel = modeOption.valueName.ifBlank { modeValue }
        NewSessionModePillState(
            option = modeOption,
            value = modeValue,
            rawLabel = rawLabel,
            label = compactModeLabel(rawLabel),
            dangerous = isFullAccessMode(modeValue, rawLabel),
        )
    } else {
        null
    }

    val nonModeOptions = options.filterNot { it.category == ConfigOption.Category.MODE && !it.isBoolean }
    val modelOption = nonModeOptions.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
    val effortOption = nonModeOptions.firstOrNull { it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean }
    val activeSpeed = options.activeSpeed()
    val ultracodeOn = options.switches().any {
        it.id.contains("ultra", ignoreCase = true) && (it.value as? ConfigValue.Bool)?.value == true
    }
    val effortLabel = if (ultracodeOn) null else effortOption?.let(::shownEffortLabel)

    val modelPill = if (modelOption != null || nonModeOptions.isNotEmpty()) {
        val modelName = modelOption?.let { opt ->
            val curVal = (opt.value as? ConfigValue.Text)?.value
            val choice = opt.choices?.firstOrNull { it.value == curVal }
            if (choice != null) splitModelChoice(choice).first else opt.valueName
        }?.takeIf { it.isNotBlank() }
            ?: agentName?.takeIf { it.isNotBlank() }
            ?: agentId?.takeIf { it.isNotBlank() }
            ?: KettuStrings.t("Options")
        NewSessionModelPillState(
            modelName = modelName,
            activeSpeed = activeSpeed,
            effortLabel = effortLabel,
            ultracodeOn = ultracodeOn,
            accessibilityLabel = formatModelAccessibilityLabel(
                modelName = modelName,
                activeSpeed = activeSpeed,
                effortLabel = if (ultracodeOn) "Ultracode" else effortLabel,
            ),
        )
    } else {
        null
    }

    return NewSessionComposerPillsState(
        mode = modePill,
        model = modelPill,
        modelSheetOptions = nonModeOptions,
    )
}

/** Observable state of the New Session prepared-session coordinator. */
internal data class NewSessionPreparedState(
    val targetKey: String? = null,
    val preparedForKey: String? = null,
    val preparedSessionId: String? = null,
    val preparing: Boolean = false,
    val refreshingModelOptions: Boolean = false,
    val optionPicks: Map<String, ConfigValue> = emptyMap(),
) {
    /** True while opening the prepared session or awaiting host options after a model switch. */
    val isRefreshingOptions: Boolean
        get() = preparing || refreshingModelOptions

    /** Returns the active prepared session id only when it still matches [expectedKey]. */
    fun matchedPreparedId(expectedKey: String?): String? =
        if (expectedKey != null && preparedForKey == expectedKey) preparedSessionId else null
}

/**
 * Coordinates the `sessions.prepare` + `sessions.setConfigOption` + `sessions.discard` lifecycle
 * for New Session, keeping per-model options (such as Codex speed / service-tier selectors and
 * reasoning effort stops) synchronized with the host before `sessions.create` runs.
 */
internal class NewSessionPreparedSessionController(
    private val scope: CoroutineScope,
) {
    private val _state = MutableStateFlow(NewSessionPreparedState())
    val state: StateFlow<NewSessionPreparedState> = _state.asStateFlow()

    private val optionQueueMutex = Mutex()
    private val inFlightOptionJobs = LinkedHashSet<Job>()

    private var currentHost: HostModel? = null
    private var currentAgentId: String? = null
    private var currentProjectPath: String? = null
    private var currentKey: String? = null
    private var currentOnline: Boolean = false
    private var currentConnectionEpoch: Long = -1L
    private var claimed: Boolean = false
    private var targetGen: Long = 0L
    private var pendingModelSwitchCount: Int = 0
    private var disposed: Boolean = false

    /** Synchronizes the prepared session whenever the host, agent, project, or connection changes. */
    fun syncTarget(
        host: HostModel?,
        agentId: String?,
        projectPath: String?,
        isOnline: Boolean,
        connectionEpoch: Long,
    ) {
        if (disposed) return
        val nextKey = newSessionStartKey(host?.id, agentId, projectPath)
        if (
            currentHost === host &&
            currentKey == nextKey &&
            currentOnline == isOnline &&
            currentConnectionEpoch == connectionEpoch
        ) {
            return
        }

        val scopeChanged = currentHost?.id != host?.id || currentAgentId != agentId
        releaseCurrentClaim()

        targetGen += 1L
        pendingModelSwitchCount = 0
        currentHost = host
        currentAgentId = agentId
        currentProjectPath = projectPath
        currentKey = nextKey
        currentOnline = isOnline
        currentConnectionEpoch = connectionEpoch

        val shouldPrepare = host != null && !agentId.isNullOrBlank() && isOnline && nextKey != null
        _state.update { cur ->
            cur.copy(
                targetKey = nextKey,
                preparedForKey = null,
                preparedSessionId = null,
                preparing = shouldPrepare,
                refreshingModelOptions = false,
                optionPicks = if (scopeChanged) emptyMap() else cur.optionPicks,
            )
        }

        if (shouldPrepare) {
            val activeHost = requireNotNull(host)
            val activeAgentId = requireNotNull(agentId)
            val activeKey = requireNotNull(nextKey)
            activeHost.claimPrepared(activeKey)
            claimed = true
            openPrepared(
                host = activeHost,
                agentId = activeAgentId,
                projectPath = projectPath,
                key = activeKey,
                gen = targetGen,
            )
        }
    }

    /** Records an option pick optimistically and forwards it to the prepared session when ready. */
    fun pickOption(
        host: HostModel?,
        agentId: String?,
        optionId: String,
        value: ConfigValue,
    ) {
        if (disposed) return
        val expectedKey = currentKey
        val hostState = host?.state?.value
        val activeOptions = resolveNewSessionOptions(
            prepared = hostState?.prepared,
            preparedForKey = _state.value.preparedForKey,
            expectedKey = expectedKey,
            agentId = agentId,
            agentOptions = hostState?.agentOptions.orEmpty(),
            picks = _state.value.optionPicks,
        )
        val agentEntry = hostState?.agentOptions?.firstOrNull { it.agentId == agentId }
        val levels = agentEntry?.levels.orEmpty()
        val noLevels = agentEntry?.noLevels.orEmpty()
        val before = _state.value.optionPicks
        val nextPicks = applyConfigOptionPick(
            picks = before,
            options = activeOptions,
            levels = levels,
            noLevels = noLevels,
            optionId = optionId,
            value = value,
        )
        val isModelPick = activeOptions.firstOrNull { it.id == optionId }
            ?.let { it.category == ConfigOption.Category.MODEL && !it.isBoolean } == true

        _state.update { it.copy(optionPicks = nextPicks) }

        val sessionId = _state.value.matchedPreparedId(expectedKey)
        if (host != null && host === currentHost && sessionId != null) {
            val gen = targetGen
            enqueueSetOption(
                host = host,
                sessionId = sessionId,
                gen = gen,
                optionId = optionId,
                value = value,
                isModelPick = isModelPick,
            )
            if (isModelPick) {
                // Forward any carried effort pick that changed when reconciling for the new model.
                for ((carriedId, carriedVal) in nextPicks) {
                    if (carriedId == optionId) continue
                    val prevVal = before[carriedId]
                    if (prevVal != null && prevVal != carriedVal) {
                        enqueueSetOption(
                            host = host,
                            sessionId = sessionId,
                            gen = gen,
                            optionId = carriedId,
                            value = carriedVal,
                            isModelPick = false,
                        )
                    }
                }
            }
        }
    }

    /** Waits until all queued `sessions.setConfigOption` calls on the prepared session settle. */
    suspend fun awaitSettled() {
        while (true) {
            val snapshot = synchronized(inFlightOptionJobs) { inFlightOptionJobs.toList() }
            if (snapshot.isEmpty()) return
            snapshot.joinAll()
        }
    }

    /** Marks the prepared session as adopted by `sessions.create` so disposal does not discard it. */
    fun markAdopted(host: HostModel, sessionId: String) {
        host.adoptPrepared(sessionId)
        _state.update { cur ->
            if (cur.preparedSessionId == sessionId) {
                cur.copy(preparedForKey = null, preparedSessionId = null)
            } else {
                cur
            }
        }
    }

    /** Releases the current prepared-session claim when New Session leaves the screen. */
    fun dispose() {
        if (disposed) return
        disposed = true
        targetGen += 1L
        releaseCurrentClaim()
        _state.update {
            it.copy(
                preparedForKey = null,
                preparedSessionId = null,
                preparing = false,
                refreshingModelOptions = false,
            )
        }
    }

    private fun releaseCurrentClaim() {
        if (!claimed) return
        val host = currentHost
        val key = currentKey
        claimed = false
        if (host != null && key != null) {
            host.releasePrepared(key)
        }
    }

    private fun openPrepared(
        host: HostModel,
        agentId: String,
        projectPath: String?,
        key: String,
        gen: Long,
    ) {
        val sent = LinkedHashMap(_state.value.optionPicks)
        scope.launch {
            // Run non-cancellably so a session opened while the user switches away is always discarded.
            val summary = withContext(NonCancellable) {
                runCatching {
                    host.client.prepareSession(
                        agentId = agentId,
                        projectPath = projectPath,
                        options = sent,
                    )
                }.getOrNull()
            }
            if (summary == null) {
                if (!disposed && gen == targetGen && currentKey == key) {
                    _state.update { it.copy(preparing = false) }
                }
                return@launch
            }
            if (disposed || gen != targetGen || currentKey != key) {
                if (!host.preparedClaimedByOthers(key)) {
                    withContext(NonCancellable) {
                        runCatching { host.client.discardSession(summary.id) }
                    }
                }
                return@launch
            }

            host.holdPrepared(summary, key)
            val liveConfig = summary.prepared?.config.orEmpty()
            val pendingToFlush = LinkedHashMap<String, ConfigValue>()
            _state.update { cur ->
                val remaining = LinkedHashMap<String, ConfigValue>()
                for ((optId, pickedVal) in cur.optionPicks) {
                    val sentVal = sent[optId]
                    if (sentVal == pickedVal && liveConfig.isNotEmpty()) {
                        // Already included in `sessions.prepare` and reflected by the prepared session.
                        continue
                    }
                    remaining[optId] = pickedVal
                    if (sentVal != pickedVal) {
                        pendingToFlush[optId] = pickedVal
                    }
                }
                cur.copy(
                    preparedForKey = key,
                    preparedSessionId = summary.id,
                    preparing = false,
                    optionPicks = remaining,
                )
            }

            if (pendingToFlush.isNotEmpty()) {
                val orderedIds = orderStartOptionIds(liveConfig, pendingToFlush.keys)
                for (optId in orderedIds) {
                    val value = pendingToFlush[optId] ?: continue
                    val isModel = liveConfig.firstOrNull { it.id == optId }
                        ?.let { it.category == ConfigOption.Category.MODEL && !it.isBoolean } == true
                    enqueueSetOption(
                        host = host,
                        sessionId = summary.id,
                        gen = gen,
                        optionId = optId,
                        value = value,
                        isModelPick = isModel,
                    )
                }
            }
        }
    }

    private fun enqueueSetOption(
        host: HostModel,
        sessionId: String,
        gen: Long,
        optionId: String,
        value: ConfigValue,
        isModelPick: Boolean,
    ) {
        if (isModelPick) {
            pendingModelSwitchCount += 1
            _state.update { it.copy(refreshingModelOptions = true) }
        }
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                optionQueueMutex.withLock {
                    if (disposed || gen != targetGen || _state.value.preparedSessionId != sessionId) {
                        return@withLock
                    }
                    val result = runCatching {
                        host.client.setConfigOption(sessionId, optionId, value)
                    }
                    if (disposed || gen != targetGen || _state.value.preparedSessionId != sessionId) {
                        return@withLock
                    }
                    if (result.isSuccess) {
                        val liveConfig = host.state.value.prepared
                            ?.takeIf { it.id == sessionId }
                            ?.prepared
                            ?.config
                            .orEmpty()
                        if (liveConfig.isNotEmpty()) {
                            _state.update { cur ->
                                val nextPicks = cur.optionPicks.filter { (key, pendingVal) ->
                                    val opt = liveConfig.firstOrNull { it.id == key }
                                    if (key == optionId && pendingVal == value) {
                                        // Settle once the prepared config reflects the value or drops the option.
                                        return@filter opt != null && opt.value != value
                                    }
                                    if (opt != null && opt.value == pendingVal) return@filter false
                                    if (isModelPick && opt == null && ConfigOption.isSpeedOptionId(key)) {
                                        // Keep cross-form speed picks only if a peer speed option exists and maps cleanly.
                                        val peer = liveConfig.firstOrNull { it.isSpeedOption }
                                        val mapped = peer?.let { resolveCrossSpeedPick(it, mapOf(key to pendingVal)) }
                                        return@filter peer != null &&
                                            peer.id !in cur.optionPicks &&
                                            mapped != null &&
                                            mapped != peer.value
                                    }
                                    true
                                }
                                cur.copy(optionPicks = nextPicks)
                            }
                        }
                    } else {
                        // Roll back the optimistic pick if the host refused it.
                        _state.update { cur ->
                            if (cur.optionPicks[optionId] == value) {
                                cur.copy(optionPicks = cur.optionPicks - optionId)
                            } else {
                                cur
                            }
                        }
                    }
                }
            } finally {
                if (isModelPick) {
                    pendingModelSwitchCount = (pendingModelSwitchCount - 1).coerceAtLeast(0)
                    if (!disposed && pendingModelSwitchCount == 0) {
                        _state.update { it.copy(refreshingModelOptions = false) }
                    }
                }
            }
        }
        synchronized(inFlightOptionJobs) { inFlightOptionJobs.add(job) }
        job.invokeOnCompletion {
            synchronized(inFlightOptionJobs) { inFlightOptionJobs.remove(job) }
        }
        job.start()
    }
}
