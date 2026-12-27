package sh.kettu.kit.model

import java.net.URLDecoder
import java.net.URLEncoder
import java.util.Locale

/** Active or target provider source for a session. */
sealed class SessionProviderTarget {
    data object Official : SessionProviderTarget()
    data class Provider(
        val providerId: String,
        val protocol: ProviderProtocol,
        val model: String,
    ) : SessionProviderTarget()
}

/** Reason a mid-session switch requires handing off to a fresh native session. */
enum class ProviderHandoffReason(val rawValue: String) {
    PROTOCOL("protocol"),
    THINKING_FORMAT("thinking-format"),
    OFFICIAL_BOUNDARY("official-boundary"),
}

/** How a mid-session provider switch takes effect, matching desktop `classifyProviderSwitch`. */
sealed class ProviderSwitchMode {
    data object InPlace : ProviderSwitchMode()
    data object SameProtocol : ProviderSwitchMode()
    data class Handoff(val reason: ProviderHandoffReason) : ProviderSwitchMode()
}

/** Resolution result for how an agent reaches a custom model provider. */
sealed class ProviderRoute {
    data class Direct(val protocol: ProviderProtocol) : ProviderRoute()
    data class Convert(
        val agentProtocol: ProviderProtocol,
        val upstreamProtocol: ProviderProtocol,
    ) : ProviderRoute()

    data class Unavailable(val reason: UnavailableReason) : ProviderRoute()

    enum class UnavailableReason {
        UNSUPPORTED_AGENT,
        NO_ENDPOINTS,
        CONVERSION_DISABLED,
        NO_COMPATIBLE_PROTOCOL,
    }

    val upstreamProtocolOrNull: ProviderProtocol?
        get() = when (this) {
            is Direct -> protocol
            is Convert -> upstreamProtocol
            is Unavailable -> null
        }
}

/** Decision for applying a picked provider/official model in a live session. */
sealed class ProviderSelectionDecision {
    data class BlockHandoff(val reason: ProviderHandoffReason) : ProviderSelectionDecision()
    data object CancelPending : ProviderSelectionDecision()
    data class QueueProvider(val sameProtocol: Boolean) : ProviderSelectionDecision()
    data object ApplyInPlace : ProviderSelectionDecision()
    data object ApplySameProtocol : ProviderSelectionDecision()
    data class StageHandoff(val reason: ProviderHandoffReason) : ProviderSelectionDecision()
}

/**
 * Pure routing, switch classification, and dynamic effort helpers aligned with desktop
 * `src/shared/agent-providers.ts` and `src/shared/provider-switch-policy.ts`.
 */
object AgentProviderRouting {
    private const val PROVIDER_CHOICE_PREFIX = "kettu-provider:"

    /** The protocols each harness speaks on its own, the ones it prefers first. */
    private val supportedProtocolsByHarness: Map<String, List<ProviderProtocol>> = mapOf(
        "claude-code" to listOf(ProviderProtocol.ANTHROPIC),
        "codex" to listOf(ProviderProtocol.RESPONSES),
        "opencode" to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT, ProviderProtocol.RESPONSES),
        "pi" to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT, ProviderProtocol.RESPONSES),
        "deepseek" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC),
        "gemini" to listOf(ProviderProtocol.GEMINI),
        "goose" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC, ProviderProtocol.GEMINI),
        "fast-agent" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC),
        "codewhale" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC),
        "deepagents" to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.RESPONSES),
        "poolside" to listOf(ProviderProtocol.CHAT),
        "dirac" to listOf(ProviderProtocol.CHAT),
        "sigit" to listOf(ProviderProtocol.CHAT),
        "glm" to listOf(ProviderProtocol.CHAT),
        "kilo" to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT, ProviderProtocol.RESPONSES),
        "junie" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC, ProviderProtocol.GEMINI),
        "mistral-vibe" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC),
        "codebuddy" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES),
        "minion" to listOf(ProviderProtocol.CHAT),
        "omp" to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.GEMINI),
        "vtcode" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC, ProviderProtocol.GEMINI),
        "qoder" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC, ProviderProtocol.GEMINI),
        "qoder-cn" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC, ProviderProtocol.GEMINI),
        "crow-cli" to listOf(ProviderProtocol.CHAT),
        "dimcode" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC, ProviderProtocol.GEMINI),
        "kimchi" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC, ProviderProtocol.GEMINI),
        "muse" to listOf(ProviderProtocol.RESPONSES),
        "trae" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC, ProviderProtocol.GEMINI),
        "zcode" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC),
        "cline" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC, ProviderProtocol.GEMINI),
        "antigravity" to listOf(ProviderProtocol.GEMINI, ProviderProtocol.CHAT),
        "copilot" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC),
        "qwen" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC, ProviderProtocol.GEMINI),
        "stakpak" to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT),
        "grok" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC),
        "minimax" to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.GEMINI),
        "kimi" to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.GEMINI),
        "droid" to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.RESPONSES, ProviderProtocol.CHAT),
        "hermes" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES),
    )

    /** Which of a provider's protocols is converted when it lacks the one the agent speaks. */
    private val conversionOrder: Map<ProviderProtocol, List<ProviderProtocol>> = mapOf(
        ProviderProtocol.ANTHROPIC to listOf(ProviderProtocol.GEMINI, ProviderProtocol.CHAT, ProviderProtocol.RESPONSES),
        ProviderProtocol.RESPONSES to listOf(ProviderProtocol.GEMINI, ProviderProtocol.CHAT, ProviderProtocol.ANTHROPIC),
        ProviderProtocol.GEMINI to listOf(ProviderProtocol.CHAT, ProviderProtocol.ANTHROPIC, ProviderProtocol.RESPONSES),
        ProviderProtocol.CHAT to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.RESPONSES, ProviderProtocol.GEMINI),
    )

    /** Harnesses that never convert: a provider must offer one of their own protocols. */
    private val directOnlyHarnesses = setOf("opencode", "pi", "deepseek")

    /** Harnesses that reach every provider through the converter. */
    private val bridgedHarnesses = setOf("glm")

    private val claudeVersion =
        Regex("""(?:^|[^a-z0-9])(fable|opus|sonnet|haiku)[\s_-]+(\d{1,2})(?:[.-](\d{1,2})(?![0-9]))?(?![0-9])""")

    private val codexEffortLevels =
        listOf("none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent")

    /** Modes of Codex itself: it sends the model another level for them, so no provider lists them. */
    private val codexModes = listOf("ultra", "persistent")
    private val codexDefaultEffortLevels = listOf("low", "medium", "high", "xhigh")
    private val claudeEffortLevels = listOf("low", "medium", "high", "xhigh", "max")
    private val claudeDefaultEffortLevels = listOf("low", "medium", "high", "max")
    private val piEffortLevels = listOf("off", "minimal", "low", "medium", "high", "xhigh", "max")
    private val piDefaultEffortLevels = listOf("off", "minimal", "low", "medium", "high")
    private val effortOrder =
        listOf("off", "none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent")
    private val nonTunableEffortValues = setOf("", "none", "off", "default")

    fun harnessId(agentId: String): String = agentId.substringBefore('~')

    fun supportedProtocols(agentOrHarnessId: String): List<ProviderProtocol> =
        supportedProtocolsByHarness[harnessId(agentOrHarnessId)].orEmpty()

    /** The protocols the agent takes this model on. Stakpak picks one by the model's name. */
    private fun supportedProtocols(harness: String, modelId: String?): List<ProviderProtocol> {
        if (harness != "stakpak" || modelId == null) return supportedProtocols(harness)
        return when {
            modelId.startsWith("anthropic/") || "claude" in modelId -> listOf(ProviderProtocol.ANTHROPIC)
            modelId.startsWith("openai/") || "gpt" in modelId -> listOf(ProviderProtocol.CHAT)
            else -> emptyList()
        }
    }

    /** Whether the agent can run a model of this name at all. */
    fun takesModel(modelId: String, agentId: String): Boolean =
        supportedProtocols(harnessId(agentId), modelId).isNotEmpty()

    fun supportsModelProviders(agentOrHarnessId: String): Boolean =
        supportedProtocols(agentOrHarnessId).isNotEmpty()

    fun providerProtocols(provider: HostModelProvider): List<ProviderProtocol> =
        provider.endpoints.availableProtocols

    fun modelProtocols(provider: HostModelProvider, model: ProviderModel? = null): List<ProviderProtocol> {
        val available = providerProtocols(provider)
        val declared = model?.protocols
        if (declared.isNullOrEmpty()) return available
        val filtered = available.filter { it in declared }
        return filtered.ifEmpty { available }
    }

    fun isConversionEnabled(binding: AgentProviderBinding?): Boolean = binding?.convert != false

    fun resolveRoute(
        agentId: String,
        provider: HostModelProvider,
        binding: AgentProviderBinding? = null,
        model: ProviderModel? = null,
    ): ProviderRoute {
        val harness = harnessId(agentId)
        if (!supportsModelProviders(harness)) {
            return ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.UNSUPPORTED_AGENT)
        }
        val supported = supportedProtocols(harness, model?.id)
        val available = modelProtocols(provider, model)
        if (supported.isEmpty()) {
            return ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.NO_COMPATIBLE_PROTOCOL)
        }
        if (available.isEmpty()) {
            return ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.NO_ENDPOINTS)
        }
        val shared = supported.firstOrNull { it in available }
        if (shared != null) {
            return if (harness in bridgedHarnesses) ProviderRoute.Convert(shared, shared) else ProviderRoute.Direct(shared)
        }
        val own = supported.first()
        val upstream = conversionOrder[own]?.firstOrNull { it in available }
        if (harness in directOnlyHarnesses || upstream == null) {
            return ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.NO_COMPATIBLE_PROTOCOL)
        }
        if (!isConversionEnabled(binding)) {
            return ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.CONVERSION_DISABLED)
        }
        return ProviderRoute.Convert(own, upstream)
    }

    /** Whether the provider is on for the agent and can be reached. */
    fun isOn(provider: HostModelProvider, agentId: String, config: AgentProvidersConfig?): Boolean {
        val binding = config?.bindings?.firstOrNull { it.providerId == provider.id } ?: return false
        return resolveRoute(agentId, provider, binding).upstreamProtocolOrNull != null
    }

    fun resolveProtocol(
        agentId: String,
        activeProvider: SessionProviderView?,
        providerRecord: HostModelProvider?,
    ): ProviderProtocol {
        if (activeProvider?.protocol != null) return activeProvider.protocol
        if (providerRecord != null) {
            val proto = resolveRoute(agentId, providerRecord).upstreamProtocolOrNull
            if (proto != null) return proto
        }
        return if (harnessId(agentId) == "codex") ProviderProtocol.RESPONSES else ProviderProtocol.ANTHROPIC
    }

    fun sameSessionProvider(a: SessionProviderView?, b: SessionProviderView?): Boolean {
        if (a == null && b == null) return true
        if (a == null || b == null) return false
        return a.providerId == b.providerId && a.model == b.model
    }

    fun classifySwitch(
        agentId: String,
        hasTurns: Boolean,
        current: SessionProviderTarget,
        next: SessionProviderTarget,
    ): ProviderSwitchMode {
        if (!hasTurns) return ProviderSwitchMode.InPlace
        if (current is SessionProviderTarget.Official && next is SessionProviderTarget.Official) {
            return ProviderSwitchMode.InPlace
        }
        if (current is SessionProviderTarget.Provider && next is SessionProviderTarget.Provider &&
            current.providerId == next.providerId
        ) {
            return ProviderSwitchMode.InPlace
        }
        if (current is SessionProviderTarget.Provider && next is SessionProviderTarget.Official) {
            val harness = harnessId(agentId)
            if (harness == "claude-code" || harness == "codex") {
                return ProviderSwitchMode.Handoff(ProviderHandoffReason.OFFICIAL_BOUNDARY)
            }
            return ProviderSwitchMode.SameProtocol
        }
        return ProviderSwitchMode.SameProtocol
    }

    fun decideSelection(
        turnBusy: Boolean,
        sessionProvider: SessionProviderView?,
        nextProvider: SessionProviderView?,
        mode: ProviderSwitchMode,
    ): ProviderSelectionDecision {
        if (turnBusy) {
            if (sameSessionProvider(sessionProvider, nextProvider)) {
                return ProviderSelectionDecision.CancelPending
            }
            if (mode is ProviderSwitchMode.Handoff) {
                return ProviderSelectionDecision.BlockHandoff(mode.reason)
            }
            return ProviderSelectionDecision.QueueProvider(sameProtocol = mode == ProviderSwitchMode.SameProtocol)
        }
        return when (mode) {
            ProviderSwitchMode.InPlace -> ProviderSelectionDecision.ApplyInPlace
            ProviderSwitchMode.SameProtocol -> ProviderSelectionDecision.ApplySameProtocol
            is ProviderSwitchMode.Handoff -> ProviderSelectionDecision.StageHandoff(mode.reason)
        }
    }

    /** Four-layer authoritative precedence for the effective session provider shown in UI. */
    fun resolveEffectiveProvider(
        hasOptimistic: Boolean,
        optimistic: SessionProviderView?,
        pendingProvider: PendingSessionProvider?,
        localSwitch: SessionProviderTarget?,
        sessionProvider: SessionProviderView?,
    ): SessionProviderView? {
        if (hasOptimistic) return optimistic
        if (pendingProvider != null) return pendingProvider.provider
        if (localSwitch != null) {
            return when (localSwitch) {
                SessionProviderTarget.Official -> null
                is SessionProviderTarget.Provider -> SessionProviderView(
                    providerId = localSwitch.providerId,
                    model = localSwitch.model,
                    protocol = localSwitch.protocol,
                )
            }
        }
        return sessionProvider
    }

    fun encodeProviderModelChoice(providerId: String, modelId: String): String {
        val encoded = URLEncoder.encode(providerId, "UTF-8").replace("+", "%20")
        return "$PROVIDER_CHOICE_PREFIX$encoded/$modelId"
    }

    fun decodeProviderModelChoice(value: String): Pair<String, String>? {
        if (!value.startsWith(PROVIDER_CHOICE_PREFIX)) return null
        val rest = value.removePrefix(PROVIDER_CHOICE_PREFIX)
        val slash = rest.indexOf('/')
        if (slash <= 0 || slash == rest.length - 1) return null
        val rawProvider = rest.substring(0, slash)
        val providerId = runCatching { URLDecoder.decode(rawProvider, "UTF-8") }.getOrElse { rawProvider }
        val modelId = rest.substring(slash + 1)
        if (providerId.isEmpty() || modelId.isEmpty()) return null
        return providerId to modelId
    }

    fun effortOptionId(agentOrHarnessId: String): String? = when (harnessId(agentOrHarnessId)) {
        "codex" -> "reasoning_effort"
        "claude-code" -> "effort"
        "pi" -> "thought_level"
        "opencode" -> "effort"
        else -> null
    }

    /**
     * The levels of a relay's model that lists none, by its name. Extra high is there for Fable, for Opus
     * and Sonnet from 4.7 and for Haiku from 5.5, as the computer reads it.
     */
    private fun claudeLevelsByName(modelId: String?): List<String> {
        val match = modelId?.lowercase()?.let(claudeVersion::find) ?: return claudeDefaultEffortLevels
        val (family, majorText, minorText) = match.destructured
        val major = majorText.toInt()
        val minor = minorText.toIntOrNull() ?: 0
        val all = when (family) {
            "fable" -> true
            "haiku" -> major >= 6 || (major == 5 && minor >= 5)
            else -> major >= 5 || (major == 4 && minor >= 7)
        }
        return if (all) claudeEffortLevels else claudeDefaultEffortLevels
    }

    fun effortLevels(agentOrHarnessId: String, model: ProviderModel?): List<String> {
        if (model?.reasoning == false) return emptyList()
        val harness = harnessId(agentOrHarnessId)
        fun normalize(raw: List<String>, allowed: List<String>, remap: Map<String, String> = emptyMap()): List<String> {
            val out = mutableListOf<String>()
            for (item in raw) {
                val mapped = remap[item] ?: item
                if (mapped in allowed && mapped !in out) out.add(mapped)
            }
            return out
        }
        return when (harness) {
            "codex" -> {
                val raw = model?.reasoningLevels
                if (!raw.isNullOrEmpty()) {
                    normalize(raw, codexEffortLevels).ifEmpty { codexDefaultEffortLevels }
                } else {
                    codexDefaultEffortLevels
                }
            }
            "claude-code" -> {
                val raw = model?.reasoningLevels
                if (!raw.isNullOrEmpty()) {
                    normalize(raw, claudeEffortLevels).ifEmpty { claudeLevelsByName(model.id) }
                } else {
                    claudeLevelsByName(model?.id)
                }
            }
            "pi" -> {
                val raw = model?.reasoningLevels
                if (!raw.isNullOrEmpty()) {
                    normalize(raw, piEffortLevels, mapOf("none" to "off")).ifEmpty { piDefaultEffortLevels }
                } else {
                    piDefaultEffortLevels
                }
            }
            else -> emptyList()
        }
    }

    /**
     * The levels a provider lists for its model, with the modes Codex offers for it ([own]) above
     * `max`. Levels the user set stay as they are.
     */
    private fun withCodexModes(levels: List<String>, model: ProviderModel?, own: ConfigOption?): List<String> {
        if (model == null || model.reasoningLevels.isNullOrEmpty() || model.levelsEdited || "max" !in levels) return levels
        val offered = own?.choices.orEmpty().map { it.value }
        return levels + codexModes.filter { it in offered && it !in levels }
    }

    fun carriedEffort(levels: List<String>, current: String?): String? {
        if (current.isNullOrEmpty() || levels.isEmpty()) return null
        if (current in levels) return current
        val currentRank = effortOrder.indexOf(current)
        if (currentRank < 0) return null
        var bestLowerRank = -1
        var bestLower: String? = null
        var bestHigherRank = Int.MAX_VALUE
        var bestHigher: String? = null
        for (level in levels) {
            val rank = effortOrder.indexOf(level)
            if (rank < 0) continue
            if (rank <= currentRank) {
                if (rank > bestLowerRank) {
                    bestLowerRank = rank
                    bestLower = level
                }
            } else {
                if (rank < bestHigherRank) {
                    bestHigherRank = rank
                    bestHigher = level
                }
            }
        }
        return bestLower ?: bestHigher
    }

    /**
     * Whether a cached or reported `thought_level` option exposes at least one tunable effort
     * choice beyond placeholder/disabled values (`""`, `"none"`, `"off"`, `"default"`).
     */
    fun hasUsableEffortChoices(option: ConfigOption?): Boolean {
        if (option == null || !option.isSelect) return false
        return option.choices.orEmpty().any {
            it.value.trim().lowercase(Locale.ROOT) !in nonTunableEffortValues
        }
    }

    fun resolveEffortOption(
        agentId: String,
        providerView: SessionProviderView?,
        providerRecord: HostModelProvider?,
        knownLevels: Map<String, ConfigOption>? = null,
        fallbackOption: ConfigOption? = null,
        pickedValue: String? = null,
    ): ConfigOption? {
        if (providerView == null) return fallbackOption
        val modelMeta = providerRecord?.models?.firstOrNull { it.id == providerView.model }
        if (modelMeta?.reasoning == false) return null

        val fallbackValue = if (hasUsableEffortChoices(fallbackOption)) fallbackOption?.stringValue else null
        val currentVal = pickedValue ?: fallbackValue
        if (modelMeta?.reasoningLevels.isNullOrEmpty()) {
            val known = knownLevels?.get(providerView.model)
            if (known != null && hasUsableEffortChoices(known)) {
                val values = known.choices.orEmpty().map { it.value }
                val carried = carriedEffort(values, currentVal) ?: known.stringValue ?: values.first()
                return known.copy(value = ConfigValue.Text(carried))
            }
        }

        val harness = harnessId(agentId)
        val optionId = effortOptionId(harness) ?: return fallbackOption
        val listed = effortLevels(harness, modelMeta)
        val levels = if (harness == "codex") {
            withCodexModes(listed, modelMeta, knownLevels?.get(providerView.model))
        } else {
            listed
        }
        if (levels.isEmpty()) return null
        val carried = carriedEffort(levels, currentVal)
        val chosen = carried ?: if ("medium" in levels) "medium" else levels.first()
        val optionName = when (harness) {
            "codex" -> "Reasoning effort"
            "pi" -> "Thinking"
            else -> "Effort"
        }
        val choices = levels.map { level ->
            val title = if (harness == "pi") {
                "Thinking: $level"
            } else {
                level.replaceFirstChar { it.titlecase(Locale.US) }
            }
            ConfigOption.Choice(value = level, name = title)
        }
        return ConfigOption(
            id = optionId,
            name = optionName,
            category = ConfigOption.Category.THOUGHT_LEVEL,
            type = "select",
            value = ConfigValue.Text(chosen),
            choices = choices,
        )
    }

    fun displayModelName(modelId: String, modelName: String?): String {
        val trimmed = modelName?.trim()
        return if (!trimmed.isNullOrEmpty()) trimmed else modelId
    }
}

/**
 * The options as they show while a model provider serves the model: the level is the one the provider's
 * model offers, at the value picked, else the nearest to the one the options hold. Without a provider
 * they stay as they are, and so do the ones a session reported while running on it
 * ([reportedOn]): a session takes no other level than its own.
 */
fun List<ConfigOption>.served(
    by: SessionProviderView?,
    agentId: String,
    record: HostModelProvider?,
    levels: Map<String, ConfigOption>?,
    picks: Map<String, ConfigValue>,
    reportedOn: SessionProviderView? = null,
): List<ConfigOption> {
    if (by == null) return this
    val reported = reportedOn != null && reportedOn.providerId == by.providerId && reportedOn.model == by.model
    if (reported && any { it.category == ConfigOption.Category.MODEL || it.category == ConfigOption.Category.THOUGHT_LEVEL }) {
        return this
    }
    val at = indexOfFirst { it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean }
    val picked = AgentProviderRouting.effortOptionId(agentId)?.let { (picks[it] as? ConfigValue.Text)?.value }
    val level = AgentProviderRouting.resolveEffortOption(
        agentId = agentId,
        providerView = by,
        providerRecord = record,
        knownLevels = levels,
        fallbackOption = getOrNull(at),
        pickedValue = picked,
    )
    return when {
        level != null && at >= 0 -> mapIndexed { i, option -> if (i == at) level else option }
        level != null -> {
            val model = indexOfFirst { it.category == ConfigOption.Category.MODEL }
            toMutableList().apply { add(if (model >= 0) model + 1 else size, level) }
        }
        record?.models?.firstOrNull { it.id == by.model }?.reasoning == false ->
            filterNot { it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean }
        else -> this
    }
}

/**
 * The models the agent offers on its own account. On a model provider the session's options name the
 * provider's model in place of the agent's, so there they come from [agent], what the host lists for
 * the agent without one, and from these options only when it lists none.
 */
fun List<ConfigOption>.officialModels(agent: AgentOptions?, onProvider: Boolean): List<ConfigOption.Choice> {
    fun List<ConfigOption>.models(): List<ConfigOption.Choice> =
        firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }?.choices.orEmpty()
    val own = if (onProvider) agent?.config.orEmpty().models() else emptyList()
    return own.ifEmpty { models() }
}

/**
 * The options of a prepared session that is back on the agent's own account. The host leaves the models
 * of the provider it was on in them until it starts, under the agent's own values, so when a name
 * differs from what [agent] lists, the models are the listed ones.
 */
fun List<ConfigOption>.onOwnAccount(agent: AgentOptions?): List<ConfigOption> {
    val own = agent?.config.orEmpty().officialModels(agent = null, onProvider = false)
    val names = own.associate { it.value to it.name }
    return map { option ->
        val stale = option.category == ConfigOption.Category.MODEL && !option.isBoolean &&
            option.choices.orEmpty().any { choice -> names[choice.value]?.let { it != choice.name } == true }
        if (stale) option.copy(choices = own) else option
    }
}
