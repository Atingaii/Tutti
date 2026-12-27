package cn.sparkon.tutti.app

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.filterNot
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.ui.composer.formatAttachmentBatchError
import cn.sparkon.tutti.ui.composer.planAttachmentBatch
import cn.sparkon.tutti.ui.session.createImageThumbnailDataUrl
import sh.kettu.kit.client.PendingSend
import sh.kettu.kit.client.addAttachment
import sh.kettu.kit.client.heldAttachments
import sh.kettu.kit.client.removeAttachment
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentProviderRouting
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.BotChat
import sh.kettu.kit.model.BotChatStart
import sh.kettu.kit.model.BotPermissionMode
import sh.kettu.kit.model.BotStartDraft
import sh.kettu.kit.model.BotUnsentStart
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.SessionDraft
import sh.kettu.kit.model.SessionProviderArg
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.UnsentMessage
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.applyConfigOptionPick
import sh.kettu.kit.model.modelName

/**
 * Resolves the config options displayed in a Bot conversation's model picker.
 *
 * When the Bot already has an active main session with live [sessionOptions], those session
 * options are returned directly so per-conversation model switches reflect the session state.
 * Before the main session is created (or before its snapshot arrives), options are derived from
 * [agentOptions] using the Bot's configured default model/effort overlaid with any local
 * [preSessionPicks] chosen for this conversation without mutating global Bot settings.
 */
internal fun resolveBotComposerOptions(
    bot: BotView,
    sessionOptions: List<ConfigOption>,
    agentOptions: List<AgentOptions>,
    preSessionPicks: Map<String, ConfigValue> = emptyMap(),
    preSessionAgentId: String? = null,
): List<ConfigOption> {
    if (sessionOptions.isNotEmpty()) {
        return sessionOptions.filterNot { it.category == ConfigOption.Category.MODE }
    }
    val effectiveAgentId = preSessionAgentId?.takeIf { it.isNotBlank() } ?: bot.agentId
    val usesBotDefaults = effectiveAgentId == bot.agentId
    val entry = agentOptions.firstOrNull { it.agentId == effectiveAgentId } ?: return emptyList()
    val picks = LinkedHashMap<String, ConfigValue>()

    val modelOption = entry.config.firstOrNull {
        it.category == ConfigOption.Category.MODEL && !it.isBoolean
    }
    val botModel = if (usesBotDefaults) bot.model?.takeIf { it.isNotBlank() } else null
    if (botModel != null && modelOption != null) {
        picks[modelOption.id] = ConfigValue.Text(botModel)
    }

    val pickedModel = modelOption?.id?.let { (preSessionPicks[it] as? ConfigValue.Text)?.value }
        ?.takeIf { it.isNotBlank() }
    val rememberedModel = if (!usesBotDefaults && modelOption != null) {
        (entry.remembered[modelOption.id] as? ConfigValue.Text)?.value?.takeIf { it.isNotBlank() }
    } else {
        null
    }
    val effectiveModel = pickedModel
        ?: botModel
        ?: rememberedModel
        ?: (modelOption?.value as? ConfigValue.Text)?.value

    val baseEffortOption = entry.config.firstOrNull {
        it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean
    }
    val modelEffortOption = entry.effortOption(effectiveModel)
    val thoughtLevelIds = entry.thoughtLevelIds

    val botEffort = if (usesBotDefaults) bot.effort?.takeIf { it.isNotBlank() } else null
    if (botEffort != null && modelEffortOption != null) {
        val candidate = ConfigValue.Text(botEffort)
        if (modelEffortOption.takes(candidate)) {
            picks[modelEffortOption.id] = candidate
            if (baseEffortOption != null && baseEffortOption.id != modelEffortOption.id) {
                picks[baseEffortOption.id] = candidate
            }
        }
    }

    for ((id, value) in preSessionPicks) {
        val isEffortPick = id in thoughtLevelIds
        if (isEffortPick && (modelEffortOption == null || !modelEffortOption.takes(value))) {
            continue
        }
        picks[id] = value
    }

    return entry.startConfig(picks).filter { option ->
        option.category == ConfigOption.Category.MODEL ||
            option.category == ConfigOption.Category.MODEL_CONFIG ||
            option.category == ConfigOption.Category.THOUGHT_LEVEL ||
            option.isSpeedSelect ||
            option.isBoolean
    }
}

/** The picks of a new Bot conversation, starting from the level the Bot itself is set to. */
internal fun botEffortPicks(
    bot: BotView,
    agentId: String,
    preSessionPicks: Map<String, ConfigValue>,
): Map<String, ConfigValue> {
    val level = bot.effort?.takeIf { it.isNotBlank() && agentId == bot.agentId } ?: return preSessionPicks
    val optionId = AgentProviderRouting.effortOptionId(agentId) ?: return preSessionPicks
    return mapOf(optionId to ConfigValue.Text(level)) + preSessionPicks
}

/**
 * Formats the active model label shown inside the Bot composer's model trigger pill.
 * Falls back gracefully to the Bot's configured model (when using the Bot's default agent)
 * or the effective agent's display name when options have not loaded or the computer is offline.
 */
internal fun resolveBotActiveModelLabel(
    bot: BotView,
    options: List<ConfigOption>,
    agentDisplayName: String?,
    effectiveAgentId: String = bot.agentId,
): String {
    val modelOption = options.firstOrNull {
        it.category == ConfigOption.Category.MODEL && !it.isBoolean
    }
    if (modelOption != null) {
        val curVal = (modelOption.value as? ConfigValue.Text)?.value
        val choice = modelOption.choices?.firstOrNull { it.value == curVal }
        val resolved = choice?.modelName?.short ?: modelOption.valueName
        if (resolved.isNotBlank()) return resolved
    }
    val fallbackBotModel = if (effectiveAgentId == bot.agentId) {
        bot.model?.takeIf { it.isNotBlank() }
    } else {
        null
    }
    return fallbackBotModel
        ?: agentDisplayName?.takeIf { it.isNotBlank() }
        ?: effectiveAgentId
}

/**
 * Resolves the native Permission Mode [ConfigOption] for a Bot conversation, using live session
 * options when available or deriving defaults from [agentOptions] + [BotPermissionMode.defaultMode]
 * prior to the first message.
 */
internal fun resolveBotModeOption(
    bot: BotView,
    chat: BotChat?,
    sessionOptions: List<ConfigOption>,
    agentOptions: List<AgentOptions>,
    preSessionPicks: Map<String, ConfigValue> = emptyMap(),
    preSessionAgentId: String? = null,
): ConfigOption? {
    val liveMode = sessionOptions.firstOrNull { it.category == ConfigOption.Category.MODE && !it.isBoolean }
    if (liveMode != null) return liveMode
    val effectiveAgentId = preSessionAgentId?.takeIf { it.isNotBlank() } ?: bot.agentId
    val entry = agentOptions.firstOrNull { it.agentId == effectiveAgentId } ?: return null
    val baseMode = entry.config.firstOrNull { it.category == ConfigOption.Category.MODE && !it.isBoolean }
        ?: return null
    val choices = baseMode.choices.orEmpty()
    val picked = (preSessionPicks[baseMode.id] as? ConfigValue.Text)?.value
    val ceiling = bot.chatCeiling(chat)
    val effectiveValue = when {
        picked != null && BotPermissionMode.isAllowed(effectiveAgentId, picked, ceiling) -> picked
        else -> BotPermissionMode.defaultMode(choices, bot.effectiveChatLevel(chat))
            ?: (baseMode.value as? ConfigValue.Text)?.value
    }
    if (effectiveValue == null) return baseMode
    return baseMode.copy(value = ConfigValue.Text(effectiveValue))
}

/** [draft] with [quote] added after what the composer already holds, once. */
internal fun draftWithQuote(draft: String, quote: String): String = when {
    draft.isBlank() -> quote
    quote.trim() in draft -> draft
    else -> draft.trimEnd() + "\n" + quote
}

/** Resolved `start` payload and post-creation option picks for a Bot's opening turn. */
internal data class BotChatStartPlan(
    val start: BotChatStart?,
    val extraPostPicks: Map<String, ConfigValue>,
)

/**
 * Builds the [BotChatStart] payload and any remaining non-start config picks (such as speed or
 * feature switches) for a Bot's first message (`bots.sendMain` or `bots.sendChat`).
 */
internal fun buildBotChatStart(
    bot: BotView?,
    effectiveAgentId: String?,
    preSessionPicks: Map<String, ConfigValue>,
    agentOptions: List<AgentOptions>,
    preSessionProvider: SessionProviderArg? = null,
): BotChatStartPlan {
    val resolvedAgentId = effectiveAgentId?.takeIf { it.isNotBlank() } ?: bot?.agentId
    val entry = resolvedAgentId?.let { id -> agentOptions.firstOrNull { it.agentId == id } }
    val modelOpt = entry?.config?.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
    val modeOpt = entry?.config?.firstOrNull { it.category == ConfigOption.Category.MODE && !it.isBoolean }
    val pickedModel = when (preSessionProvider) {
        is SessionProviderArg.Provider -> AgentProviderRouting.encodeProviderModelChoice(
            preSessionProvider.view.providerId,
            preSessionProvider.view.model,
        )
        else -> modelOpt?.id?.let { (preSessionPicks[it] as? ConfigValue.Text)?.value }
            ?.takeIf { it.isNotBlank() }
    }
    val pickedEffort = entry?.thoughtLevelIds
        ?.firstNotNullOfOrNull { (preSessionPicks[it] as? ConfigValue.Text)?.value }
        ?.takeIf { it.isNotBlank() }
    val pickedMode = modeOpt?.id?.let { (preSessionPicks[it] as? ConfigValue.Text)?.value }
        ?.takeIf { it.isNotBlank() }
    val agentOverridden = resolvedAgentId != null && (bot == null || resolvedAgentId != bot.agentId)
    val start = if (agentOverridden || pickedModel != null || pickedEffort != null || pickedMode != null) {
        BotChatStart(
            agentId = resolvedAgentId,
            model = pickedModel,
            effort = pickedEffort,
            mode = pickedMode,
        )
    } else {
        null
    }
    val extraPostPicks = preSessionPicks.filterKeys { key ->
        key != modelOpt?.id && key != modeOpt?.id && key !in (entry?.thoughtLevelIds ?: emptySet())
    }
    return BotChatStartPlan(start = start, extraPostPicks = extraPostPicks)
}

/** Local composer state held for a Bot conversation before its first session exists. */
data class BotPreSessionState(
    val draft: String = "",
    val attachments: List<Attachment> = emptyList(),
    val uploading: Int = 0,
    val attachmentErrors: List<String> = emptyList(),
    /** Failed first-message attempts preserved when the composer already holds a new draft. */
    val unsent: List<UnsentMessage> = emptyList(),
    /** Optional per-conversation agent override chosen before the first message; null uses `bot.agentId`. */
    val agentId: String? = null,
    val preSessionPicks: Map<String, ConfigValue> = emptyMap(),
    val provider: SessionProviderArg? = null,
    val sending: Boolean = false,
    /** How each of [unsent] starts the conversation when it is sent again, by its id. */
    val unsentStarts: Map<String, BotUnsentStart> = emptyMap(),
    /** The draft's send that got no answer, so it may have arrived; the draft emptied drops it. */
    val pendingSend: PendingSend? = null,
) {
    /** True when an agent, a model or an option was picked for this conversation. */
    val hasPicks: Boolean
        get() = agentId != null || preSessionPicks.isNotEmpty() || provider != null

    /** True when the composer holds text or at least one uploaded attachment ready to send. */
    val hasPayload: Boolean
        get() = draft.isNotBlank() || attachments.isNotEmpty()

    /** Effective agent ID that will start this conversation when the first message is sent. */
    fun effectiveAgentId(bot: BotView): String =
        agentId?.takeIf { it.isNotBlank() } ?: bot.agentId

    /** What the box holds, as a message of it goes. */
    internal fun content(): List<UserContent> = buildList {
        val text = draft.trim()
        if (text.isNotEmpty()) add(UserContent.Text(text))
        attachments.forEach { add(UserContent.Ref(ContentRef.AttachmentRef(it))) }
    }

    /** What the user picked for the conversation, which decides how its first message runs. */
    internal fun picksFingerprint(): String = if (!hasPicks) {
        ""
    } else {
        PendingSend.fingerprint(
            listOf(agentId.orEmpty(), provider.toString()) + preSessionPicks.toSortedMap().map { (id, value) -> "$id=$value" },
        )
    }

    internal fun toDraft(): SessionDraft = SessionDraft(
        text = draft,
        attachments = attachments,
        unsent = unsent,
        pending = pendingSend.takeIf { hasPayload },
        botStart = if (hasPicks || unsentStarts.isNotEmpty()) {
            BotStartDraft(
                agentId = agentId,
                options = preSessionPicks,
                provider = provider?.viewOrNull,
                providerOfficial = provider is SessionProviderArg.Official,
                unsent = unsentStarts,
            )
        } else {
            null
        },
    )

    internal companion object {
        fun of(saved: SessionDraft?, unsureWords: String = ""): BotPreSessionState {
            if (saved == null) return BotPreSessionState()
            val start = saved.botStart
            return BotPreSessionState(
                draft = saved.text,
                attachments = saved.attachments,
                unsent = saved.unsent.map { if (it.send?.unsure == true) it.copy(failure = unsureWords) else it },
                pendingSend = saved.pending,
                agentId = start?.agentId,
                preSessionPicks = start?.options.orEmpty(),
                provider = start?.provider?.let { SessionProviderArg.Provider(it) }
                    ?: SessionProviderArg.Official.takeIf { start?.providerOfficial == true },
                unsentStarts = start?.unsent.orEmpty(),
            )
        }
    }
}

/**
 * State controller for a Bot conversation's first-message composer (before `bot.mainSessionId`
 * exists): manages multi-select attachment uploads, per-item removal, validation error notices,
 * failed first-message retry items, temporary per-conversation model overrides, and opening
 * `bots.sendMain` / `bots.sendChat` dispatch.
 *
 * Once `bot.mainSessionId` is created, `BotChatScreen` delegates composer text, attachments, and
 * model selection directly to the backing `SessionModel` so all session semantics match iOS and
 * Desktop. Neither path ever mutates the Bot's global configuration (`bots.update`).
 *
 * [HostModel.botComposer] keeps one for each conversation, so it outlives the screen. With a
 * [draftKey] what it holds is also saved on the device, as a session's draft is.
 */
class BotComposerController(
    val botId: String,
    private val host: HostModel,
    private val nowMs: () -> Long = { System.currentTimeMillis() },
    private val draftKey: String? = null,
) {
    private val scope = CoroutineScope(SupervisorJob(host.scopeJob) + host.dispatcher)
    private val _state = MutableStateFlow(BotPreSessionState.of(draftKey?.let(host::readDraft), host.unsureWords))
    val state: StateFlow<BotPreSessionState> = _state.asStateFlow()
    private val uploadHandoffLock = Any()
    private var uploadHandoffSessionId: String? = null
    /** Asking the host whether a first message without an answer arrived, by its request id. */
    private val sendChecks = HashMap<String, Job>()
    /** Attachments restored with the draft are checked with the host once, as it keeps them. */
    private var attachmentsChecked = _state.value.attachments.isEmpty()

    init {
        if (draftKey != null) {
            scope.launch {
                // A message on its way stays saved until the computer has answered.
                _state.filterNot { it.sending }.map { it.toDraft() }.distinctUntilChanged().drop(1)
                    .collect { host.saveDraft(draftKey, it) }
            }
        }
    }

    /**
     * Asks the computer whether the first messages without an answer arrived, from the start when it
     * is asked already, as once it is back.
     */
    fun checkPendingSends() {
        if (!host.isOnline) return
        synchronized(sendChecks) {
            sendChecks.values.forEach { it.cancel() }
            sendChecks.clear()
        }
        val cur = _state.value
        (listOfNotNull(cur.pendingSend) + cur.unsent.mapNotNull { it.send }).filter { it.unsure }.forEach { pending ->
            val check = scope.launch {
                val arrived = pending.confirm(
                    client = host.client,
                    isCurrent = {
                        val now = _state.value
                        now.pendingSend?.requestId == pending.requestId ||
                            now.unsent.any { it.send?.requestId == pending.requestId }
                    },
                )
                if (arrived) sendArrived(pending)
            }
            synchronized(sendChecks) { sendChecks[pending.requestId] = check }
        }
    }

    /** The message had arrived: it goes from here, unless what the box holds was changed since. */
    private fun sendArrived(pending: PendingSend) {
        _state.update { cur ->
            val gone = cur.unsent.filter { it.send?.requestId == pending.requestId }.map { it.id }.toSet()
            val left = cur.copy(
                unsent = cur.unsent.filterNot { it.id in gone },
                unsentStarts = cur.unsentStarts - gone,
            )
            when {
                cur.pendingSend?.requestId != pending.requestId -> left
                PendingSend.message(cur.content()) != pending.message -> left.copy(pendingSend = null)
                else -> left.copy(draft = "", attachments = emptyList(), pendingSend = null)
            }
        }
    }

    /** Drops restored attachments whose records the computer no longer holds, which would fail the message. */
    fun checkRestoredAttachments() {
        if (attachmentsChecked || !host.isOnline) return
        attachmentsChecked = true
        val ids = _state.value.attachments.map { it.id }
        if (ids.isEmpty()) return
        scope.launch {
            // The computer lets go of the attachments of a message it got.
            val pending = _state.value.pendingSend
            if (pending != null && runCatching { host.client.checkSend(pending.scope, pending.requestId) }.getOrDefault(false)) {
                sendArrived(pending)
                return@launch
            }
            val held = try {
                host.client.heldAttachments(ids).toSet()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                // A computer without the call refuses a missing one when the message is sent.
                return@launch
            }
            val gone = _state.value.attachments.filter { it.id in ids && it.id !in held }
            if (gone.isEmpty()) return@launch
            _state.update { cur -> cur.copy(attachments = cur.attachments - gone.toSet()) }
            host.app?.showToast(
                KettuStrings.tf("The computer no longer has %@. Add it again to send it.", gone.joinToString(", ") { it.name }),
            )
        }
    }

    /** Forgets what was picked, once the conversation has a session with picks of its own. */
    fun clearPicks() {
        _state.update { if (it.sending) it else it.copy(agentId = null, preSessionPicks = emptyMap(), provider = null) }
    }

    fun updateDraft(text: String) {
        _state.update {
            it.copy(draft = text, pendingSend = it.pendingSend.takeIf { _ -> text.isNotBlank() || it.attachments.isNotEmpty() })
        }
    }

    /**
     * Moves any pre-session draft text, uploaded attachments, and failed unsent items into
     * [sessionModel], clearing them from pre-session state so [dispose] will not delete
     * transferred attachments on the host. When [armUploadHandoff] is true and pre-session uploads
     * are still in flight, those completions are forwarded directly to [sessionModel] once they
     * finish.
     */
    fun migrateDraftTo(sessionModel: SessionModel, armUploadHandoff: Boolean = false) {
        val pending = synchronized(uploadHandoffLock) {
            val snapshot = _state.getAndUpdate { cur ->
                if (cur.draft.isEmpty() && cur.attachments.isEmpty() && cur.unsent.isEmpty()) {
                    cur
                } else {
                    cur.copy(
                        draft = "",
                        attachments = emptyList(),
                        attachmentErrors = emptyList(),
                        unsent = emptyList(),
                        unsentStarts = emptyMap(),
                        pendingSend = null,
                    )
                }
            }
            if (armUploadHandoff && snapshot.uploading > 0) {
                uploadHandoffSessionId = sessionModel.ref.sessionId
            }
            snapshot
        }
        if (pending.draft.isNotEmpty() || pending.attachments.isNotEmpty() || pending.unsent.isNotEmpty()) {
            sessionModel.adoptPreSessionDraft(
                text = pending.draft,
                attachments = pending.attachments,
                unsent = pending.unsent,
                pendingSend = pending.pendingSend,
            )
        }
    }

    fun dismissAttachmentErrors() {
        _state.update { it.copy(attachmentErrors = emptyList()) }
    }

    /**
     * Switches the pre-session agent override for this Bot conversation without mutating global
     * Bot settings, clearing incompatible model/effort/mode picks from the previous agent.
     */
    fun selectPreSessionAgent(
        targetAgentId: String,
        bot: BotView,
        agentOptions: List<AgentOptions> = host.state.value.agentOptions,
    ) {
        val cleaned = targetAgentId.trim()
        if (cleaned.isEmpty()) return
        _state.update { cur ->
            val currentEffective = cur.effectiveAgentId(bot)
            if (cleaned == currentEffective) return@update cur
            val nextOverride = cleaned.takeIf { it != bot.agentId }
            cur.copy(
                agentId = nextOverride,
                preSessionPicks = emptyMap(),
                provider = null,
            )
        }
        if (host.isOnline && agentOptions.none { it.agentId == cleaned }) {
            scope.launch { host.refreshAgentOptions() }
        }
    }

    /**
     * Stages a temporary model or model-option override for the upcoming Bot conversation without
     * overwriting the Bot's global default configuration.
     */
    fun pickPreSessionOption(
        optionId: String,
        value: ConfigValue,
        agentId: String,
        agentOptions: List<AgentOptions>,
    ) {
        _state.update { cur ->
            val entry = agentOptions.firstOrNull { it.agentId == agentId }
            val next = if (entry != null) {
                applyConfigOptionPick(
                    picks = cur.preSessionPicks,
                    options = entry.startConfig(cur.preSessionPicks),
                    levels = entry.levels.orEmpty(),
                    optionId = optionId,
                    value = value,
                    noLevels = entry.noLevels.orEmpty(),
                )
            } else {
                LinkedHashMap(cur.preSessionPicks).apply { put(optionId, value) }
            }
            cur.copy(preSessionPicks = next)
        }
    }

    /**
     * Stages a custom model provider or official model override before the Bot's first message,
     * respecting per-agent `officialDisabled` settings.
     */
    fun pickPreSessionProvider(
        selection: ModelPickerProviderSelection,
        agentId: String,
        agentOptions: List<AgentOptions>,
    ) {
        if (selection.provider == null && host.isOfficialDisabled(agentId)) return
        val entry = agentOptions.firstOrNull { it.agentId == agentId }
        val modelOpt = entry?.config?.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
        if (selection.provider != null) {
            val view = SessionProviderView(
                providerId = selection.provider.id,
                model = selection.modelId,
                protocol = selection.protocol,
            )
            _state.update { cur ->
                val cleanedPicks = if (modelOpt != null) cur.preSessionPicks - modelOpt.id else cur.preSessionPicks
                cur.copy(
                    provider = SessionProviderArg.Provider(view),
                    preSessionPicks = cleanedPicks,
                )
            }
        } else {
            _state.update { cur ->
                val nextPicks = if (modelOpt != null) {
                    applyConfigOptionPick(
                        picks = cur.preSessionPicks,
                        options = entry.startConfig(cur.preSessionPicks),
                        levels = entry.levels.orEmpty(),
                        optionId = modelOpt.id,
                        value = ConfigValue.Text(selection.modelId),
                        noLevels = entry.noLevels.orEmpty(),
                    )
                } else {
                    cur.preSessionPicks
                }
                cur.copy(
                    provider = SessionProviderArg.Official,
                    preSessionPicks = nextPicks,
                )
            }
        }
    }

    /**
     * Uploads a multi-selected batch of images or files sequentially for the Bot's first message.
     * Enforces the per-message attachment cap and keeps valid items if part of the batch fails.
     */
    fun attachBatch(
        loads: List<suspend () -> Triple<ByteArray, String, String>>,
        onAdded: () -> Unit = {},
    ) {
        if (loads.isEmpty()) return
        if (!host.isOnline) {
            val offlineMsg = KettuStrings.t("Computer is offline")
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
        synchronized(uploadHandoffLock) {
            if (_state.value.uploading == 0) {
                uploadHandoffSessionId = null
            }
            _state.update {
                it.copy(
                    uploading = it.uploading + plan.accepted.size,
                    attachmentErrors = initialErrors,
                )
            }
        }
        scope.launch {
            var left = plan.accepted.size
            var addedCount = 0
            val errors = initialErrors.toMutableList()
            try {
                for (load in plan.accepted) {
                    val failure = uploadSingle(load)
                    if (failure == null) {
                        addedCount += 1
                    } else {
                        errors += failure
                    }
                    left -= 1
                    _state.update { it.copy(uploading = (it.uploading - 1).coerceAtLeast(0)) }
                }
            } finally {
                synchronized(uploadHandoffLock) {
                    val updated = if (left > 0) {
                        _state.updateAndGet { it.copy(uploading = (it.uploading - left).coerceAtLeast(0)) }
                    } else {
                        _state.value
                    }
                    if (updated.uploading == 0) {
                        uploadHandoffSessionId = null
                    }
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

    private suspend fun uploadSingle(load: suspend () -> Triple<ByteArray, String, String>): String? =
        try {
            val (bytes, mimeType, name) = load()
            val thumb = if (host.dispatcher == Dispatchers.Unconfined) {
                createImageThumbnailDataUrl(bytes, mimeType)
            } else {
                withContext(Dispatchers.Default) { createImageThumbnailDataUrl(bytes, mimeType) }
            }
            val record = host.client.addAttachment(bytes = bytes, mimeType = mimeType, name = name, thumb = thumb)
            val handoffSessionId = synchronized(uploadHandoffLock) {
                val target = uploadHandoffSessionId
                if (target == null) {
                    _state.update { it.copy(attachments = it.attachments + record) }
                }
                target
            }
            if (handoffSessionId != null) {
                host.sessionModel(handoffSessionId).adoptPreSessionDraft(
                    text = "",
                    attachments = listOf(record),
                    prepend = false,
                )
            }
            null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Failed to upload attachment")
        }

    /** Removes a single uploaded pre-session attachment locally and on the host. */
    fun removeAttachment(id: String) {
        val shouldDeleteOnHost = synchronized(uploadHandoffLock) {
            var referencedInUnsent = false
            _state.update { cur ->
                referencedInUnsent = cur.unsent.any { msg -> id in msg.attachmentIds() }
                val left = cur.copy(attachments = cur.attachments.filterNot { it.id == id })
                if (left.hasPayload) left else left.copy(pendingSend = null)
            }
            !referencedInUnsent
        }
        if (shouldDeleteOnHost) {
            scope.launch { runCatching { host.client.removeAttachment(id) } }
        }
    }

    /**
     * Sends the Bot's opening message (text, attachments, or both) via `bots.sendMain`, forwarding
     * any pre-session agent/model/effort/native-mode picks in [BotChatStart] and applying any extra
     * switches via `sessions.setConfigOption` without touching the Bot's global configuration.
     */
    fun sendFirstMessage(
        bot: BotView? = host.state.value.bots.firstOrNull { it.id == botId },
        agentOptions: List<AgentOptions> = host.state.value.agentOptions,
        onSuccess: (sessionId: String) -> Unit = {},
        onFailure: (String) -> Unit = {},
    ) {
        dispatchFirstSend(
            chatId = null,
            bot = bot,
            agentOptions = agentOptions,
            onSuccess = onSuccess,
            onFailure = onFailure,
        )
    }

    /**
     * Sends the opening message for a specific Bot chat (`chatId`) via `bots.sendChat`, forwarding
     * any pre-session agent/model/effort/native-mode picks in [BotChatStart].
     */
    fun sendFirstChatMessage(
        bot: BotView,
        chatId: String,
        agentOptions: List<AgentOptions>,
        onSuccess: (sessionId: String) -> Unit = {},
        onFailure: (String) -> Unit = {},
    ) {
        dispatchFirstSend(
            chatId = chatId,
            bot = bot,
            agentOptions = agentOptions,
            onSuccess = onSuccess,
            onFailure = onFailure,
        )
    }

    /** Retries a failed pre-session opening message via its original `bots.sendMain` / `bots.sendChat` route and start plan. */
    fun retryUnsent(
        id: String,
        onSuccess: (sessionId: String) -> Unit = {},
        onFailure: (String) -> Unit = {},
    ) {
        var target: UnsentMessage? = null
        var pending: BotUnsentStart? = null
        var offline = false
        synchronized(uploadHandoffLock) {
            val cur = _state.value
            val found = cur.unsent.firstOrNull { it.id == id } ?: return
            val request = cur.unsentStarts[id] ?: return
            if (cur.sending) return
            if (!host.isOnline) {
                offline = true
            } else {
                val send = found.send ?: PendingSend(scope = botId, message = PendingSend.message(found.content))
                target = found.copy(send = send)
                pending = request
                saveOnItsWay(
                    cur.copy(unsent = cur.unsent.map { if (it.id == id) it.copy(send = send.copy(unsure = true)) else it }),
                )
                _state.update { latest ->
                    latest.copy(
                        unsent = latest.unsent.filterNot { it.id == id },
                        unsentStarts = latest.unsentStarts - id,
                        sending = true,
                    )
                }
            }
        }
        if (offline) {
            onFailure(KettuStrings.t("Computer is offline"))
            return
        }
        val message = target ?: return
        val request = pending ?: return
        executeFirstSend(
            chatId = request.chatId,
            text = message.text,
            content = message.content,
            startPlan = BotChatStartPlan(start = request.start, extraPostPicks = request.options),
            unsentMessage = message,
            pendingRequest = request,
            restoreDraftIfEmpty = null,
            restoreAttachmentsIfEmpty = emptyList(),
            onSuccess = onSuccess,
            onFailure = onFailure,
        )
    }

    /** Retries the oldest pre-session unsent message (used by the strip's Send now action). */
    fun retryNextUnsent(
        onSuccess: (sessionId: String) -> Unit = {},
        onFailure: (String) -> Unit = {},
    ) {
        val next = _state.value.unsent.firstOrNull { it.failure == null }
            ?: _state.value.unsent.firstOrNull()
            ?: return
        retryUnsent(
            id = next.id,
            onSuccess = onSuccess,
            onFailure = onFailure,
        )
    }

    /** Moves a failed pre-session message back into the composer for editing without dropping any current draft. */
    fun editUnsent(id: String) {
        synchronized(uploadHandoffLock) {
            _state.update { cur ->
                val message = cur.unsent.firstOrNull { it.id == id }
                if (message == null) {
                    cur
                } else {
                    val records = message.attachmentRefs()
                    val next = cur.copy(
                        unsent = cur.unsent.filterNot { it.id == id },
                        unsentStarts = cur.unsentStarts - id,
                        draft = when {
                            message.text.isEmpty() -> cur.draft
                            cur.draft.isEmpty() -> message.text
                            else -> message.text + "\n" + cur.draft
                        },
                        attachments = (records + cur.attachments).distinctBy { it.id },
                    )
                    val send = message.send?.takeIf { it.unsure && !cur.hasPayload }
                    // The picks it went with stay with it, so this is the same send only without others.
                    if (send == null) next else next.copy(pendingSend = send.copy(options = next.picksFingerprint()))
                }
            }
        }
        checkPendingSends()
    }

    /** Discards a failed pre-session message and deletes any host attachments it uniquely owns. */
    fun removeUnsent(id: String) {
        val removedAttachmentIds = synchronized(uploadHandoffLock) {
            var target: UnsentMessage? = null
            var stillReferenced: Set<String> = emptySet()
            _state.update { cur ->
                val found = cur.unsent.firstOrNull { it.id == id }
                target = found
                if (found == null) {
                    cur
                } else {
                    val remainingUnsent = cur.unsent.filterNot { it.id == id }
                    stillReferenced = buildSet {
                        cur.attachments.forEach { add(it.id) }
                        remainingUnsent.forEach { msg -> msg.attachmentIds().forEach { add(it) } }
                    }
                    cur.copy(unsent = remainingUnsent, unsentStarts = cur.unsentStarts - id)
                }
            }
            val found = target ?: return
            found.attachmentIds().filterNot { it in stillReferenced }
        }
        if (removedAttachmentIds.isNotEmpty()) {
            scope.launch {
                removedAttachmentIds.forEach { attId -> runCatching { host.client.removeAttachment(attId) } }
            }
        }
    }

    private fun dispatchFirstSend(
        chatId: String?,
        bot: BotView?,
        agentOptions: List<AgentOptions>,
        onSuccess: (sessionId: String) -> Unit,
        onFailure: (String) -> Unit,
    ) {
        var captured: BotPreSessionState? = null
        var offline = false
        fun sendOf(state: BotPreSessionState): PendingSend =
            PendingSend.next(state.pendingSend, botId, PendingSend.message(state.content()), state.picksFingerprint())
        synchronized(uploadHandoffLock) {
            _state.update { cur ->
                if (!cur.hasPayload || cur.sending || cur.uploading > 0) {
                    captured = null
                    offline = false
                    cur
                } else if (!host.isOnline) {
                    captured = null
                    offline = true
                    cur
                } else {
                    captured = cur.copy(pendingSend = sendOf(cur))
                    offline = false
                    cur.copy(
                        draft = "",
                        attachments = emptyList(),
                        attachmentErrors = emptyList(),
                        pendingSend = null,
                        sending = true,
                    )
                }
            }
            captured?.let { saveOnItsWay(it.copy(pendingSend = it.pendingSend?.copy(unsure = true))) }
        }
        if (offline) {
            onFailure(KettuStrings.t("Computer is offline"))
            return
        }
        val sent = captured ?: return
        val trimmed = sent.draft.trim()
        val savedDraft = sent.draft
        val savedAttachments = sent.attachments
        val startPlan = resolveStartPlan(sent, bot, agentOptions)
        val content = sent.content()
        val unsentMessage = UnsentMessage(
            text = trimmed,
            content = content,
            createdAt = nowMs(),
            send = sent.pendingSend,
        )
        executeFirstSend(
            chatId = chatId,
            text = trimmed,
            content = content,
            startPlan = startPlan,
            unsentMessage = unsentMessage,
            pendingRequest = BotUnsentStart(
                chatId = chatId,
                start = startPlan.start,
                options = startPlan.extraPostPicks,
            ),
            restoreDraftIfEmpty = savedDraft,
            restoreAttachmentsIfEmpty = savedAttachments,
            onSuccess = onSuccess,
            onFailure = onFailure,
        )
    }

    /** Saves the message with its send before it goes, in case the app ends before the answer. */
    private fun saveOnItsWay(state: BotPreSessionState) {
        if (draftKey != null) host.saveDraft(draftKey, state.toDraft())
    }

    private fun resolveStartPlan(
        cur: BotPreSessionState,
        bot: BotView?,
        agentOptions: List<AgentOptions>,
    ): BotChatStartPlan {
        val effectiveAgentId = cur.agentId?.takeIf { it.isNotBlank() } ?: bot?.agentId
        val savedProvider = cur.provider
        val effectivePreProvider = if (effectiveAgentId != null) {
            savedProvider?.takeUnless {
                it is SessionProviderArg.Official && host.isOfficialDisabled(effectiveAgentId)
            } ?: if (savedProvider == null && host.isOfficialDisabled(effectiveAgentId)) {
                host.defaultProviderView(effectiveAgentId)?.let { SessionProviderArg.Provider(it) }
            } else {
                null
            }
        } else {
            savedProvider
        }
        return buildBotChatStart(
            bot = bot,
            effectiveAgentId = effectiveAgentId,
            preSessionPicks = cur.preSessionPicks,
            agentOptions = agentOptions,
            preSessionProvider = effectivePreProvider,
        )
    }

    private fun executeFirstSend(
        chatId: String?,
        text: String,
        content: List<UserContent>,
        startPlan: BotChatStartPlan,
        unsentMessage: UnsentMessage,
        pendingRequest: BotUnsentStart,
        restoreDraftIfEmpty: String?,
        restoreAttachmentsIfEmpty: List<Attachment>,
        onSuccess: (sessionId: String) -> Unit,
        onFailure: (String) -> Unit,
    ) {
        scope.launch {
            val result = if (chatId != null) {
                host.sendBotChat(
                    botId = botId,
                    chatId = chatId,
                    text = text,
                    content = content,
                    start = startPlan.start,
                    requestId = unsentMessage.send?.requestId,
                )
            } else {
                host.sendBotMain(
                    botId = botId,
                    text = text,
                    content = content,
                    start = startPlan.start,
                )
            }
            result
                .onSuccess { sentResult ->
                    val sessionModel = host.sessionModel(sentResult.sessionId)
                    migrateDraftTo(sessionModel, armUploadHandoff = true)
                    _state.update {
                        it.copy(
                            sending = false,
                            agentId = null,
                            preSessionPicks = emptyMap(),
                            provider = null,
                        )
                    }
                    if (startPlan.extraPostPicks.isNotEmpty()) {
                        startPlan.extraPostPicks.forEach { (optId, value) ->
                            sessionModel.setConfigOption(optId, value)
                        }
                    }
                    onSuccess(sentResult.sessionId)
                }
                .onFailure { err ->
                    if (err is CancellationException) throw err
                    val pending = unsentMessage.send?.failed(err)
                    val failureText = if (pending != null) host.unsureWords else formatFirstSendFailure(err)
                    synchronized(uploadHandoffLock) {
                        _state.update { latest ->
                            if (restoreDraftIfEmpty != null && !latest.hasPayload && latest.uploading == 0) {
                                latest.copy(
                                    draft = restoreDraftIfEmpty,
                                    attachments = restoreAttachmentsIfEmpty,
                                    pendingSend = pending,
                                    sending = false,
                                )
                            } else {
                                val kept = unsentMessage.copy(failure = failureText, send = pending)
                                latest.copy(
                                    unsent = (latest.unsent.filterNot { it.id == kept.id } + kept)
                                        .sortedBy { it.createdAt },
                                    unsentStarts = latest.unsentStarts + (kept.id to pendingRequest),
                                    sending = false,
                                )
                            }
                        }
                    }
                    // The state can be what was last saved from it, while the disk has the send.
                    saveOnItsWay(_state.value)
                    checkPendingSends()
                    onFailure(failureText)
                }
        }
    }

    private fun formatFirstSendFailure(error: Throwable): String {
        val offline = (error as? HostRpcException)?.code == "offline"
        return error.message?.takeIf { it.isNotBlank() }
            ?: if (offline) KettuStrings.t("Computer is offline") else KettuStrings.t("Failed to send message")
    }

    /**
     * Drops what the composer holds, as once its conversation is deleted: cleans up any unsent
     * uploaded attachments on the host and cancels in-flight coroutines.
     */
    fun dispose() {
        val unsentIds = synchronized(uploadHandoffLock) {
            uploadHandoffSessionId = null
            val snapshot = _state.getAndUpdate { BotPreSessionState() }
            buildSet {
                snapshot.attachments.forEach { add(it.id) }
                snapshot.unsent.forEach { msg -> msg.attachmentIds().forEach { add(it) } }
            }.toList()
        }
        if (unsentIds.isNotEmpty()) {
            val cleanupScope = CoroutineScope(SupervisorJob() + host.dispatcher)
            cleanupScope.launch {
                unsentIds.forEach { id -> runCatching { host.client.removeAttachment(id) } }
                cleanupScope.cancel()
            }
        }
        scope.cancel()
        if (draftKey != null) host.saveDraft(draftKey, SessionDraft())
    }
}

private fun UnsentMessage.attachmentRefs(): List<Attachment> =
    content.mapNotNull { ((it as? UserContent.Ref)?.ref as? ContentRef.AttachmentRef)?.attachment }

private fun UnsentMessage.attachmentIds(): List<String> =
    attachmentRefs().map { it.id }
