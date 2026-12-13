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

    private val supportedProtocolsByHarness: Map<String, List<ProviderProtocol>> = mapOf(
        "claude-code" to listOf(ProviderProtocol.ANTHROPIC),
        "codex" to listOf(ProviderProtocol.RESPONSES),
        "opencode" to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT, ProviderProtocol.RESPONSES),
        "pi" to listOf(ProviderProtocol.ANTHROPIC, ProviderProtocol.CHAT, ProviderProtocol.RESPONSES),
        "deepseek" to listOf(ProviderProtocol.CHAT, ProviderProtocol.RESPONSES, ProviderProtocol.ANTHROPIC),
        "gemini" to listOf(ProviderProtocol.GEMINI),
    )

    private data class ConversionPreference(
        val agentProtocol: ProviderProtocol,
        val upstreams: List<ProviderProtocol>,
    )

    private val conversionPreferenceByHarness: Map<String, ConversionPreference> = mapOf(
        "claude-code" to ConversionPreference(
            ProviderProtocol.ANTHROPIC,
            listOf(ProviderProtocol.GEMINI, ProviderProtocol.CHAT, ProviderProtocol.RESPONSES),
        ),
        "codex" to ConversionPreference(
            ProviderProtocol.RESPONSES,
            listOf(ProviderProtocol.GEMINI, ProviderProtocol.CHAT, ProviderProtocol.ANTHROPIC),
        ),
        "gemini" to ConversionPreference(
            ProviderProtocol.GEMINI,
            listOf(ProviderProtocol.CHAT, ProviderProtocol.ANTHROPIC, ProviderProtocol.RESPONSES),
        ),
    )

    private val codexEffortLevels = listOf("none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra")
    private val codexDefaultEffortLevels = listOf("low", "medium", "high", "xhigh")
    private val claudeEffortLevels = listOf("low", "medium", "high", "xhigh", "max")
    private val claudeDefaultEffortLevels = listOf("low", "medium", "high", "max")
    private val piEffortLevels = listOf("off", "minimal", "low", "medium", "high", "xhigh")
    private val piDefaultEffortLevels = listOf("off", "low", "medium", "high", "xhigh")
    private val effortOrder = listOf("off", "none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra")

    fun harnessId(agentId: String): String = agentId.substringBefore('~')

    fun supportedProtocols(agentOrHarnessId: String): List<ProviderProtocol> =
        supportedProtocolsByHarness[harnessId(agentOrHarnessId)].orEmpty()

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
        val supported = supportedProtocols(harness)
        if (supported.isEmpty()) {
            return ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.UNSUPPORTED_AGENT)
        }
        val available = modelProtocols(provider, model)
        for (proto in supported) {
            if (proto in available) {
                return ProviderRoute.Direct(proto)
            }
        }
        if (available.isEmpty()) {
            return ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.NO_ENDPOINTS)
        }
        val pref = conversionPreferenceByHarness[harness]
        if (pref != null) {
            for (upstream in pref.upstreams) {
                if (upstream !in available) continue
                if (!isConversionEnabled(binding)) {
                    return ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.CONVERSION_DISABLED)
                }
                return ProviderRoute.Convert(pref.agentProtocol, upstream)
            }
        }
        return ProviderRoute.Unavailable(ProviderRoute.UnavailableReason.NO_COMPATIBLE_PROTOCOL)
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
                    normalize(raw, claudeEffortLevels).ifEmpty { claudeDefaultEffortLevels }
                } else {
                    claudeDefaultEffortLevels
                }
            }
            "pi" -> {
                val raw = model?.reasoningLevels
                if (!raw.isNullOrEmpty()) {
                    normalize(raw, piEffortLevels, mapOf("none" to "off", "max" to "xhigh"))
                } else if (model?.reasoning == true) {
                    piDefaultEffortLevels
                } else {
                    emptyList()
                }
            }
            else -> emptyList()
        }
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

        val currentVal = pickedValue ?: fallbackOption?.stringValue
        if (modelMeta?.reasoningLevels.isNullOrEmpty()) {
            val known = knownLevels?.get(providerView.model)
            val knownChoices = known?.choices
            if (known != null && !knownChoices.isNullOrEmpty()) {
                val values = knownChoices.map { it.value }
                val carried = carriedEffort(values, currentVal) ?: known.stringValue ?: values.first()
                return known.copy(value = ConfigValue.Text(carried))
            }
        }

        val harness = harnessId(agentId)
        val optionId = effortOptionId(harness) ?: return fallbackOption
        val levels = effortLevels(harness, modelMeta)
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
