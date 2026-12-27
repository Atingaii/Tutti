package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import java.net.URI
import java.util.Locale
import kotlin.math.round
import kotlin.math.roundToInt

// Model provider wire types matching desktop `src/shared/providers.ts` and `src/shared/agent-providers.ts`.
// Secrets never cross the wire in read models; clients only receive masked key state.

@Serializable(with = ProviderProtocolSerializer::class)
enum class ProviderProtocol(val rawValue: String) {
    ANTHROPIC("anthropic"),
    CHAT("chat"),
    RESPONSES("responses"),
    GEMINI("gemini");

    companion object {
        fun fromRaw(raw: String?): ProviderProtocol =
            entries.firstOrNull { it.rawValue == raw } ?: CHAT
    }
}

private object ProviderProtocolSerializer : KSerializer<ProviderProtocol> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ProviderProtocol", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ProviderProtocol) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): ProviderProtocol =
        ProviderProtocol.fromRaw(decoder.decodeString())
}

@Serializable(with = ProviderAuthKindSerializer::class)
enum class ProviderAuthKind(val rawValue: String) {
    BEARER("bearer"),
    X_API_KEY("x-api-key"),
    NONE("none");

    companion object {
        fun fromRaw(raw: String?): ProviderAuthKind =
            entries.firstOrNull { it.rawValue == raw } ?: BEARER
    }
}

private object ProviderAuthKindSerializer : KSerializer<ProviderAuthKind> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ProviderAuthKind", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ProviderAuthKind) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): ProviderAuthKind =
        ProviderAuthKind.fromRaw(decoder.decodeString())
}

@Serializable(with = ProviderPresetCategorySerializer::class)
enum class ProviderPresetCategory(val rawValue: String) {
    OFFICIAL("official"),
    CODING_PLAN("coding_plan"),
    AGGREGATOR("aggregator"),
    LOCAL("local");

    companion object {
        fun fromRaw(raw: String?): ProviderPresetCategory =
            entries.firstOrNull { it.rawValue == raw } ?: OFFICIAL
    }
}

private object ProviderPresetCategorySerializer : KSerializer<ProviderPresetCategory> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ProviderPresetCategory", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ProviderPresetCategory) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): ProviderPresetCategory =
        ProviderPresetCategory.fromRaw(decoder.decodeString())
}

@Serializable(with = ProviderKindSerializer::class)
enum class ProviderKind(val rawValue: String) {
    PRESET("preset"),
    CUSTOM("custom"),
    LOCAL("local"),
    PLUGIN("plugin");

    companion object {
        fun fromRaw(raw: String?): ProviderKind =
            entries.firstOrNull { it.rawValue == raw } ?: CUSTOM
    }
}

private object ProviderKindSerializer : KSerializer<ProviderKind> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ProviderKind", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ProviderKind) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): ProviderKind =
        ProviderKind.fromRaw(decoder.decodeString())
}

@Serializable(with = ProviderModelSourceSerializer::class)
enum class ProviderModelSource(val rawValue: String) {
    PRESET("preset"),
    SYNCED("synced"),
    CUSTOM("custom");

    companion object {
        fun fromRaw(raw: String?): ProviderModelSource =
            entries.firstOrNull { it.rawValue == raw } ?: CUSTOM
    }
}

private object ProviderModelSourceSerializer : KSerializer<ProviderModelSource> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ProviderModelSource", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ProviderModelSource) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): ProviderModelSource =
        ProviderModelSource.fromRaw(decoder.decodeString())
}

@Serializable(with = ProviderConnectionStateSerializer::class)
enum class ProviderConnectionState(val rawValue: String) {
    UNKNOWN("unknown"),
    CONNECTED("connected"),
    UNREACHABLE("unreachable"),
    AUTH_ERROR("auth_error"),
    ERROR("error");

    companion object {
        fun fromRaw(raw: String?): ProviderConnectionState =
            entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object ProviderConnectionStateSerializer : KSerializer<ProviderConnectionState> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ProviderConnectionState", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ProviderConnectionState) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): ProviderConnectionState =
        ProviderConnectionState.fromRaw(decoder.decodeString())
}

@Serializable(with = ProviderTestOutcomeSerializer::class)
enum class ProviderTestOutcome(val rawValue: String) {
    OK("ok"),
    NO_MODELS_ENDPOINT("no_models_endpoint"),
    AUTH_ERROR("auth_error"),
    UNREACHABLE("unreachable"),
    ERROR("error");

    companion object {
        fun fromRaw(raw: String?): ProviderTestOutcome =
            entries.firstOrNull { it.rawValue == raw } ?: ERROR
    }
}

private object ProviderTestOutcomeSerializer : KSerializer<ProviderTestOutcome> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ProviderTestOutcome", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ProviderTestOutcome) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): ProviderTestOutcome =
        ProviderTestOutcome.fromRaw(decoder.decodeString())
}

enum class ProviderProbeMode(val rawValue: String) {
    MODELS("models"),
    MINIMAL_REQUEST("minimal_request"),
}

/** Base URL per wire protocol (up to the API version segment, e.g. `/v1` or `/anthropic`). */
@Serializable
data class ProviderEndpoints(
    val anthropic: String? = null,
    val chat: String? = null,
    val responses: String? = null,
    val gemini: String? = null,
) {
    val availableProtocols: List<ProviderProtocol>
        get() = buildList {
            if (!anthropic.isNullOrBlank()) add(ProviderProtocol.ANTHROPIC)
            if (!chat.isNullOrBlank()) add(ProviderProtocol.CHAT)
            if (!responses.isNullOrBlank()) add(ProviderProtocol.RESPONSES)
            if (!gemini.isNullOrBlank()) add(ProviderProtocol.GEMINI)
        }

    fun url(proto: ProviderProtocol): String? {
        val raw = when (proto) {
            ProviderProtocol.ANTHROPIC -> anthropic
            ProviderProtocol.CHAT -> chat
            ProviderProtocol.RESPONSES -> responses
            ProviderProtocol.GEMINI -> gemini
        }
        return raw?.trim()?.takeIf { it.isNotEmpty() }
    }

    val primaryHost: String?
        get() {
            for (proto in ProviderProtocol.entries) {
                val raw = url(proto) ?: continue
                val host = runCatching { URI(raw).host }.getOrNull()
                if (!host.isNullOrBlank()) return host
            }
            return null
        }

    fun toJson(): JsonObject = buildJsonObject {
        url(ProviderProtocol.ANTHROPIC)?.let { put("anthropic", it) }
        url(ProviderProtocol.CHAT)?.let { put("chat", it) }
        url(ProviderProtocol.RESPONSES)?.let { put("responses", it) }
        url(ProviderProtocol.GEMINI)?.let { put("gemini", it) }
    }
}

@Serializable
data class ModelPrice(
    val currency: String,
    val input: Double,
    val output: Double,
    val cacheRead: Double? = null,
    val cacheWrite: Double? = null,
)

@Serializable(with = ProviderModelSerializer::class)
data class ProviderModel(
    val id: String,
    val name: String? = null,
    val contextWindow: Int? = null,
    val maxOutputTokens: Int? = null,
    val reasoning: Boolean? = null,
    val reasoningLevels: List<String>? = null,
    val protocols: List<ProviderProtocol>? = null,
    val price: ModelPrice? = null,
    val enabled: Boolean = true,
    val recommended: Boolean? = null,
    val source: ProviderModelSource = ProviderModelSource.CUSTOM,
    val missingUpstream: Boolean? = null,
    val userModified: Boolean? = null,
    /** Whether the user set the effort levels, by the marks the computer keeps. It is only read. */
    val levelsEdited: Boolean = false,
    /** Whether Codex runs the model with a context length of its own instead. It is only read. */
    val codexKeepsWindow: Boolean = false,
) {
    val displayName: String
        get() = name?.takeIf { it.isNotEmpty() } ?: id

    /** The context length an agent goes by, or null when it is not known. */
    fun contextWindow(agentId: String): Int? =
        contextWindow.takeUnless { codexKeepsWindow && AgentProviderRouting.harnessId(agentId) == "codex" }
}

private object ProviderModelSerializer : KSerializer<ProviderModel> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("ProviderModel")

    override fun serialize(encoder: Encoder, value: ProviderModel) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("ProviderModel only supports JSON encoding")
        val obj = buildJsonObject {
            put("id", value.id)
            value.name?.let { put("name", it) }
            put("contextWindow", value.contextWindow?.let { JsonPrimitive(it) } ?: JsonNull)
            value.maxOutputTokens?.let { put("maxOutputTokens", it) }
            value.reasoning?.let { put("reasoning", it) }
            value.reasoningLevels?.let { list ->
                put("reasoningLevels", JsonArray(list.map { JsonPrimitive(it) }))
            }
            value.protocols?.let { list ->
                put("protocols", JsonArray(list.map { JsonPrimitive(it.rawValue) }))
            }
            put("price", value.price?.let { ModelJson.encodeToJsonElement(it) } ?: JsonNull)
            put("enabled", value.enabled)
            value.recommended?.let { put("recommended", it) }
            put("source", value.source.rawValue)
            value.missingUpstream?.let { put("missingUpstream", it) }
            value.userModified?.let { put("userModified", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): ProviderModel {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("ProviderModel only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("ProviderModel must be a JSON object")
        val id = obj.str("id") ?: throw SerializationException("ProviderModel missing id")
        val reasoningLevels = (obj["reasoningLevels"] as? JsonArray)
            ?.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
        val protocols = (obj["protocols"] as? JsonArray)
            ?.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
            ?.map { ProviderProtocol.fromRaw(it) }
        val price = obj["price"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<ModelPrice>(it) }.getOrNull()
        }
        return ProviderModel(
            id = id,
            name = obj.str("name"),
            contextWindow = obj.int("contextWindow"),
            maxOutputTokens = obj.int("maxOutputTokens"),
            reasoning = obj.bool("reasoning"),
            reasoningLevels = reasoningLevels,
            protocols = protocols,
            price = price,
            enabled = obj.bool("enabled") ?: true,
            recommended = obj.bool("recommended"),
            source = ProviderModelSource.fromRaw(obj.str("source")),
            missingUpstream = obj.bool("missingUpstream"),
            userModified = obj.bool("userModified"),
            levelsEdited = levelsEdited(obj),
            codexKeepsWindow = obj.bool("codexKeepsWindow") == true,
        )
    }

    /** A field is marked `true`, or "maybe" when an earlier version marked the model as a whole. */
    private fun levelsEdited(obj: JsonObject): Boolean {
        val edits = obj["edits"] as? JsonObject
            ?: return obj.bool("userModified") == true && obj.bool("onlyTicked") != true
        return edits.bool("reasoning") == true || edits.str("reasoning") == "maybe"
    }
}

@Serializable
data class ProviderKeySummary(
    val set: Boolean = false,
    val last4: String? = null,
    val plainText: Boolean? = null,
)

@Serializable
data class ProviderBalancePart(
    val kind: String = "",
    val label: String? = null,
    val amount: Double = 0.0,
    val currency: String = "USD",
)

@Serializable
data class HostProviderBalance(
    val total: Double? = null,
    val currency: String = "USD",
    val parts: List<ProviderBalancePart>? = null,
    val fetchedAt: Double = 0.0,
    val error: String? = null,
)

@Serializable
data class ProviderBalanceSpec(
    val reader: String,
    val url: String? = null,
)

@Serializable(with = ProviderStatusSerializer::class)
data class ProviderStatus(
    val state: ProviderConnectionState = ProviderConnectionState.UNKNOWN,
    val checkedAt: Double? = null,
    val latencyMs: Int? = null,
    val error: String? = null,
)

private object ProviderStatusSerializer : KSerializer<ProviderStatus> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("ProviderStatus")

    override fun serialize(encoder: Encoder, value: ProviderStatus) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("ProviderStatus only supports JSON encoding")
        val obj = buildJsonObject {
            put("state", value.state.rawValue)
            value.checkedAt?.let { put("checkedAt", it) }
            value.latencyMs?.let { put("latencyMs", it) }
            value.error?.let { put("error", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): ProviderStatus {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("ProviderStatus only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return ProviderStatus()
        val latency = obj.int("latencyMs") ?: obj.double("latencyMs")?.roundToInt()
        return ProviderStatus(
            state = ProviderConnectionState.fromRaw(obj.str("state")),
            checkedAt = obj.double("checkedAt"),
            latencyMs = latency,
            error = obj.str("error"),
        )
    }
}

@Serializable
data class ProviderBudget(
    val monthlyAmount: Double,
    val currency: String,
)

@Serializable
data class ProviderPresetModel(
    val id: String,
    val name: String? = null,
    val contextWindow: Int? = null,
    val maxOutputTokens: Int? = null,
    val reasoning: Boolean? = null,
    val reasoningLevels: List<String>? = null,
    val protocols: List<ProviderProtocol>? = null,
    val price: ModelPrice? = null,
    val recommended: Boolean? = null,
) {
    fun toProviderModel(enabled: Boolean = true): ProviderModel = ProviderModel(
        id = id,
        name = name,
        contextWindow = contextWindow,
        maxOutputTokens = maxOutputTokens,
        reasoning = reasoning,
        reasoningLevels = reasoningLevels,
        protocols = protocols,
        price = price,
        enabled = enabled,
        recommended = recommended,
        source = ProviderModelSource.PRESET,
    )
}

@Serializable
data class ProviderPresetRoute(
    val id: String,
    val label: String = "",
    val zhLabel: String? = null,
    val endpoints: ProviderEndpoints = ProviderEndpoints(),
)

@Serializable
data class ProviderPreset(
    val id: String,
    val name: String,
    val zhName: String? = null,
    val icon: String = "",
    val category: ProviderPresetCategory = ProviderPresetCategory.OFFICIAL,
    val currency: String? = null,
    val keyUrl: String? = null,
    val isCodingPlan: Boolean? = null,
    val endpoints: ProviderEndpoints = ProviderEndpoints(),
    val routes: List<ProviderPresetRoute> = emptyList(),
    val authKind: ProviderAuthKind = ProviderAuthKind.BEARER,
    val headers: Map<String, String>? = null,
    val balance: ProviderBalanceSpec? = null,
    val models: List<ProviderPresetModel> = emptyList(),
)

@Serializable
data class ProviderPresetsState(
    val sequence: Int = 0,
    val updatedAt: String = "",
    val pricesAsOf: String = "",
    val source: String = "bundled",
    val presets: List<ProviderPreset> = emptyList(),
)

@Serializable
data class HostModelProvider(
    val id: String,
    val name: String,
    val icon: String = "",
    val kind: ProviderKind = ProviderKind.CUSTOM,
    val presetId: String? = null,
    val followPresetUpdates: Boolean = false,
    val isLocal: Boolean = false,
    val endpoints: ProviderEndpoints = ProviderEndpoints(),
    val authKind: ProviderAuthKind = ProviderAuthKind.BEARER,
    val headers: Map<String, String> = emptyMap(),
    val key: ProviderKeySummary = ProviderKeySummary(),
    val currency: String? = null,
    val balanceSpec: ProviderBalanceSpec? = null,
    val balance: HostProviderBalance? = null,
    val budget: ProviderBudget? = null,
    val status: ProviderStatus = ProviderStatus(),
    val models: List<ProviderModel> = emptyList(),
    val createdAt: Double = 0.0,
    val updatedAt: Double = 0.0,
) {
    val enabledModelsCount: Int get() = models.count { it.enabled }
}

data class ProviderCreateInput(
    val id: String? = null,
    val name: String,
    val icon: String? = null,
    val presetId: String? = null,
    val followPresetUpdates: Boolean? = null,
    val endpoints: ProviderEndpoints,
    val authKind: ProviderAuthKind? = null,
    val headers: Map<String, String>? = null,
    val apiKey: String? = null,
    val currency: String? = null,
    val balanceSpec: ProviderBalanceSpec? = null,
    val budget: ProviderBudget? = null,
    val models: List<ProviderModel>? = null,
) {
    fun toJson(): JsonObject = buildJsonObject {
        put("name", name)
        put("endpoints", endpoints.toJson())
        if (!id.isNullOrBlank()) put("id", id)
        if (!icon.isNullOrBlank()) put("icon", icon)
        if (!presetId.isNullOrBlank()) put("presetId", presetId)
        followPresetUpdates?.let { put("followPresetUpdates", it) }
        authKind?.let { put("authKind", it.rawValue) }
        if (!headers.isNullOrEmpty()) {
            put("headers", buildJsonObject { headers.forEach { (k, v) -> put(k, v) } })
        }
        if (!apiKey.isNullOrEmpty()) put("apiKey", apiKey)
        if (!currency.isNullOrBlank()) put("currency", currency)
        balanceSpec?.let { put("balanceSpec", ModelJson.encodeToJsonElement(it)) }
        budget?.let { put("budget", ModelJson.encodeToJsonElement(it)) }
        models?.let { put("models", ModelJson.encodeToJsonElement(it)) }
    }
}

data class ProviderUpdatePatch(
    val name: String? = null,
    val icon: String? = null,
    val followPresetUpdates: Boolean? = null,
    val endpoints: ProviderEndpoints? = null,
    val authKind: ProviderAuthKind? = null,
    val headers: Map<String, String>? = null,
    val currency: String? = null,
    val models: List<ProviderModel>? = null,
) {
    fun toJson(): JsonObject = buildJsonObject {
        name?.let { put("name", it) }
        icon?.let { put("icon", it) }
        followPresetUpdates?.let { put("followPresetUpdates", it) }
        endpoints?.let { put("endpoints", it.toJson()) }
        authKind?.let { put("authKind", it.rawValue) }
        headers?.let { map ->
            put("headers", buildJsonObject { map.forEach { (k, v) -> put(k, v) } })
        }
        currency?.let { put("currency", it) }
        models?.let { put("models", ModelJson.encodeToJsonElement(it)) }
    }
}

data class ProviderTestInput(
    val providerId: String? = null,
    val endpoints: ProviderEndpoints? = null,
    val authKind: ProviderAuthKind? = null,
    val headers: Map<String, String>? = null,
    val apiKey: String? = null,
    val modelId: String? = null,
    val probeMode: ProviderProbeMode? = null,
) {
    fun toJson(): JsonObject = buildJsonObject {
        providerId?.let { put("providerId", it) }
        endpoints?.let { put("endpoints", it.toJson()) }
        authKind?.let { put("authKind", it.rawValue) }
        if (!headers.isNullOrEmpty()) {
            put("headers", buildJsonObject { headers.forEach { (k, v) -> put(k, v) } })
        }
        if (!apiKey.isNullOrEmpty()) put("apiKey", apiKey)
        modelId?.let { put("modelId", it) }
        probeMode?.let { put("probeMode", it.rawValue) }
    }
}

@Serializable
data class ProviderDiscoveredModel(
    val id: String,
    val name: String? = null,
    val contextWindow: Int? = null,
    val maxOutputTokens: Int? = null,
    val reasoning: Boolean? = null,
    val reasoningLevels: List<String>? = null,
    val protocols: List<ProviderProtocol>? = null,
) {
    fun toSyncedModel(enabled: Boolean = true): ProviderModel = ProviderModel(
        id = id,
        name = name,
        contextWindow = contextWindow,
        maxOutputTokens = maxOutputTokens,
        reasoning = reasoning,
        reasoningLevels = reasoningLevels,
        protocols = protocols,
        price = null,
        enabled = enabled,
        source = ProviderModelSource.SYNCED,
    )
}

@Serializable(with = ProviderTestResultSerializer::class)
data class ProviderTestResult(
    val outcome: ProviderTestOutcome,
    val isLocal: Boolean = false,
    val latencyMs: Int? = null,
    val models: List<ProviderDiscoveredModel> = emptyList(),
    val message: String? = null,
    val httpStatus: Int? = null,
)

private object ProviderTestResultSerializer : KSerializer<ProviderTestResult> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("ProviderTestResult")

    override fun serialize(encoder: Encoder, value: ProviderTestResult) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("ProviderTestResult only supports JSON encoding")
        val obj = buildJsonObject {
            put("outcome", value.outcome.rawValue)
            put("isLocal", value.isLocal)
            value.latencyMs?.let { put("latencyMs", it) }
            put("models", ModelJson.encodeToJsonElement(value.models))
            value.message?.let { put("message", it) }
            value.httpStatus?.let { put("httpStatus", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): ProviderTestResult {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("ProviderTestResult only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("ProviderTestResult must be a JSON object")
        val latency = obj.int("latencyMs") ?: obj.double("latencyMs")?.roundToInt()
        val models = (obj["models"] as? JsonArray)?.let {
            runCatching { ModelJson.decodeFromJsonElement<List<ProviderDiscoveredModel>>(it) }.getOrNull()
        } ?: emptyList()
        return ProviderTestResult(
            outcome = ProviderTestOutcome.fromRaw(obj.str("outcome")),
            isLocal = obj.bool("isLocal") ?: false,
            latencyMs = latency,
            models = models,
            message = obj.str("message"),
            httpStatus = obj.int("httpStatus"),
        )
    }
}

@Serializable
data class ProviderSyncModelsResult(
    val providerId: String,
    val upstreamCount: Int = 0,
    val added: List<ProviderDiscoveredModel> = emptyList(),
    val missing: List<String> = emptyList(),
    val unchanged: List<String> = emptyList(),
)

data class ProviderSyncApplyInput(
    val providerId: String,
    val add: List<ProviderModel>? = null,
    val remove: List<String>? = null,
) {
    fun toJson(): JsonObject = buildJsonObject {
        put("providerId", providerId)
        add?.let { put("add", ModelJson.encodeToJsonElement(it)) }
        remove?.let { list -> put("remove", JsonArray(list.map { JsonPrimitive(it) })) }
    }
}

@Serializable
data class DiscoveredConfigProvider(
    val id: String,
    val agentId: String,
    val harnessId: String = "",
    val sourceFile: String = "",
    val sourceFileName: String = "",
    @SerialName("protocol")
    val protocolKind: ProviderProtocol = ProviderProtocol.CHAT,
    val baseUrl: String = "",
    val hostLabel: String = "",
    val endpointField: String = "",
    val keyField: String? = null,
    val authKind: ProviderAuthKind = ProviderAuthKind.BEARER,
    val keyFound: Boolean = false,
    val keyLast4: String? = null,
    val headers: Map<String, String>? = null,
    val isLocal: Boolean = false,
    val model: String? = null,
    val modelField: String? = null,
    val fastModel: String? = null,
    val subagentModel: String? = null,
    val contextWindow: Int? = null,
    val configKey: String? = null,
    val matchedPresetId: String? = null,
    val matchedPresetName: String? = null,
    val matchedProviderId: String? = null,
    val matchedProviderName: String? = null,
) {
    val effectiveHarnessId: String get() = harnessId.ifBlank { agentId }
    val effectiveHostLabel: String get() = hostLabel.ifBlank { baseUrl }
}

data class ProviderImportInput(
    val agentId: String,
    val discoveredId: String,
    val name: String,
    val bindAgent: Boolean? = true,
) {
    fun toJson(): JsonObject = buildJsonObject {
        put("agentId", agentId)
        put("discoveredId", discoveredId)
        put("name", name)
        bindAgent?.let { put("bindAgent", it) }
    }
}

@Serializable
data class ProviderImportResult(
    val provider: HostModelProvider,
    val agentId: String,
)

/** A model provider bound to one agent (`agentProviders.listAll`). */
@Serializable
data class AgentProviderBinding(
    val providerId: String,
    val mainModel: String = "",
    val fastModel: String? = null,
    val subagentModel: String? = null,
    val contextWindow: Int? = null,
    val convert: Boolean? = null,
) {
    /** What is left out stays as the host has it. */
    fun toJson(): JsonObject = buildJsonObject {
        put("providerId", providerId)
        if (mainModel.isNotEmpty()) put("mainModel", mainModel)
        fastModel?.let { put("fastModel", it) }
        subagentModel?.let { put("subagentModel", it) }
        contextWindow?.let { put("contextWindow", it) }
        convert?.let { put("convert", it) }
    }
}

/** What turning a provider on or off for several agents came to. */
data class ProviderAgentsChange(
    /** The agents it worked for, with the providers they use now. */
    val configs: Map<String, AgentProvidersConfig>,
    /** The agents it did not work for, with the reason. */
    val failures: Map<String, String>,
)

/** Default model/provider selection remembered for new sessions of an agent. */
@Serializable
data class AgentDefaultProviderChoice(
    val kind: String,
    val providerId: String? = null,
    val model: String? = null,
) {
    val isProvider: Boolean get() = kind == "provider"

    fun toJson(): JsonObject = buildJsonObject {
        put("kind", kind)
        providerId?.let { put("providerId", it) }
        model?.let { put("model", it) }
    }

    companion object {
        fun official(model: String? = null): AgentDefaultProviderChoice =
            AgentDefaultProviderChoice(kind = "official", providerId = null, model = model)

        fun provider(providerId: String, model: String? = null): AgentDefaultProviderChoice =
            AgentDefaultProviderChoice(kind = "provider", providerId = providerId, model = model)
    }
}

@Serializable
data class AgentProvidersConfig(
    val bindings: List<AgentProviderBinding> = emptyList(),
    val defaultSelection: AgentDefaultProviderChoice? = null,
    val officialDisabled: Boolean? = null,
) {
    val isOfficialDisabled: Boolean get() = officialDisabled == true
}

/** Active custom model provider bound to a session (`session.provider` / `summary.provider`). */
@Serializable
data class SessionProviderView(
    val providerId: String,
    val model: String,
    val protocol: ProviderProtocol? = null,
) {
    fun toJson(): JsonObject = buildJsonObject {
        put("providerId", providerId)
        put("model", model)
        protocol?.let { put("protocol", it.rawValue) }
    }
}

/** Queued provider switch while a turn is running (`session.pendingProvider`). */
@Serializable
data class PendingSessionProvider(
    val provider: SessionProviderView? = null,
    val sameProtocol: Boolean = false,
)

/** Result returned by `sessions.setProvider`. */
@Serializable
data class SessionProviderSwitchResult(
    val applied: String,
    val provider: SessionProviderView? = null,
    val pending: Boolean? = null,
)

/** Explicit provider parameter for session create/prepare/switch RPCs (`null` for official vs provider object). */
sealed class SessionProviderArg {
    data object Official : SessionProviderArg()
    data class Provider(val view: SessionProviderView) : SessionProviderArg()

    fun toJsonElement(): JsonElement = when (this) {
        Official -> JsonNull
        is Provider -> view.toJson()
    }

    val viewOrNull: SessionProviderView?
        get() = when (this) {
            Official -> null
            is Provider -> view
        }
}

/** Formatting helpers aligned with desktop `src/shared/agent-providers.ts`. */
object ProviderFormat {
    val contextWindowPresets: List<Int> = listOf(64_000, 128_000, 200_000, 256_000, 400_000, 1_000_000)

    fun contextTokens(tokens: Int): String {
        if (tokens <= 0) return ""
        if (tokens >= 1_000_000 && tokens % 1_000_000 == 0) {
            return "${tokens / 1_000_000}M"
        }
        if (tokens >= 1_000) {
            return "${(tokens / 1000.0).roundToInt()}K"
        }
        return "$tokens"
    }

    fun currencySymbol(code: String): String? = when (code.trim().uppercase(Locale.ROOT)) {
        "CNY", "RMB", "JPY" -> "¥"
        "USD" -> "$"
        "EUR" -> "€"
        "GBP" -> "£"
        else -> null
    }

    fun money(amount: Double, currency: String): String {
        val fixed = String.format(Locale.US, "%.2f", amount)
        val sym = currencySymbol(currency)
        return if (sym != null) "$sym$fixed" else "$fixed ${currency.trim().uppercase(Locale.ROOT)}"
    }

    fun compactPriceAmount(amount: Double, currency: String): String {
        val number = if (round(amount) == amount) {
            amount.toInt().toString()
        } else {
            String.format(Locale.US, "%.2g", amount)
        }
        val sym = currencySymbol(currency)
        return if (sym != null) "$sym$number" else "$number ${currency.trim().uppercase(Locale.ROOT)}"
    }

    fun balance(balance: HostProviderBalance?): String? {
        val total = balance?.total ?: return null
        if (!total.isFinite()) return null
        return money(total, balance.currency)
    }
}
