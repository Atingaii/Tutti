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
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import java.util.Locale

// ============================================================================
// Session MCP servers, held tool changes, tool diff review, and mcp_change
// thread cards (1:1 parity with KettuKit SessionMcp.swift & McpToolChanges.swift)
// ============================================================================

/** Runtime state of a session's MCP server as known by the host. */
@Serializable(with = SessionMcpRunStateSerializer::class)
sealed class SessionMcpRunState {
    data class Running(val instances: Int = 1) : SessionMcpRunState()
    data object Idle : SessionMcpRunState()
    data object Starting : SessionMcpRunState()
    data object NeedsSignIn : SessionMcpRunState()

    /** Run directly by the agent harness, so Kettu neither starts nor inspects it. */
    data object ByAgent : SessionMcpRunState()

    data class Error(val reason: String = "") : SessionMcpRunState()

    /** Any newer state reported by a future host version. */
    data object Other : SessionMcpRunState()
}

private object SessionMcpRunStateSerializer : KSerializer<SessionMcpRunState> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("SessionMcpRunState")

    override fun serialize(encoder: Encoder, value: SessionMcpRunState) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SessionMcpRunState only supports JSON encoding")
        val obj = when (value) {
            is SessionMcpRunState.Running -> buildJsonObject {
                put("state", "running")
                put("instances", value.instances)
            }
            SessionMcpRunState.Idle -> buildJsonObject { put("state", "idle") }
            SessionMcpRunState.Starting -> buildJsonObject { put("state", "starting") }
            SessionMcpRunState.NeedsSignIn -> buildJsonObject { put("state", "needs-sign-in") }
            SessionMcpRunState.ByAgent -> buildJsonObject { put("state", "by-agent") }
            is SessionMcpRunState.Error -> buildJsonObject {
                put("state", "error")
                put("reason", value.reason)
            }
            SessionMcpRunState.Other -> buildJsonObject { put("state", "other") }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SessionMcpRunState {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SessionMcpRunState only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return SessionMcpRunState.Other
        return when (obj.str("state")) {
            "running" -> SessionMcpRunState.Running(instances = obj.flexInt("instances") ?: 1)
            "idle" -> SessionMcpRunState.Idle
            "starting" -> SessionMcpRunState.Starting
            "needs-sign-in" -> SessionMcpRunState.NeedsSignIn
            "by-agent" -> SessionMcpRunState.ByAgent
            "error" -> SessionMcpRunState.Error(reason = obj.str("reason") ?: "")
            else -> SessionMcpRunState.Other
        }
    }
}

/**
 * How a server's tools differ from those accepted by the user.
 * Held changes keep new/changed tools from agents until reviewed and accepted.
 */
@Serializable
data class SessionMcpToolChanges(
    val serverId: String,
    @SerialName("guard")
    val guardKind: Guard,
    val added: List<String> = emptyList(),
    val changed: List<String> = emptyList(),
    /** Tools gone from the server: displayed for awareness, never held waiting for acceptance. */
    val removed: List<String> = emptyList(),
    /** Timestamp in host milliseconds when unaccepted tools were first observed. */
    val since: Double = 0.0,
) {
    @Serializable(with = SessionMcpToolGuardSerializer::class)
    enum class Guard(val rawValue: String) {
        HOLD("hold"),
        NOTE("note"),
        BY_AGENT("by-agent");

        companion object {
            fun fromRaw(raw: String?): Guard =
                entries.firstOrNull { it.rawValue == raw } ?: NOTE
        }
    }

    /** Number of tools waiting to be accepted (added + changed). */
    val count: Int get() = added.size + changed.size

    /** True when tools are actively held back from agents pending acceptance. */
    val holds: Boolean get() = guardKind == Guard.HOLD && count > 0
}

private object SessionMcpToolGuardSerializer : KSerializer<SessionMcpToolChanges.Guard> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("SessionMcpToolGuard", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: SessionMcpToolChanges.Guard) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): SessionMcpToolChanges.Guard =
        SessionMcpToolChanges.Guard.fromRaw(decoder.decodeString())
}

/** A tool's description and input JSON schema, as previously accepted or as currently listed. */
@Serializable
data class SessionMcpToolDefinition(
    val name: String,
    val description: String? = null,
    val inputSchema: JsonElement? = null,
)

/** One tool's diff entry returned by `market.mcpToolDiff` for held-change review. */
@Serializable
data class SessionMcpToolDiff(
    val name: String,
    val kind: Kind,
    val before: SessionMcpToolDefinition? = null,
    val after: SessionMcpToolDefinition? = null,
) {
    @Serializable
    enum class Kind(val rawValue: String) {
        @SerialName("added") ADDED("added"),
        @SerialName("changed") CHANGED("changed"),
        @SerialName("removed") REMOVED("removed"),
    }

    /** One diff line: removed (`added == false`) or added (`added == true`). */
    data class Line(
        val added: Boolean,
        val text: String,
    )

    val id: String get() = name

    /** Description diff lines for added or changed tools; empty when unchanged or removed. */
    val descriptionLines: List<Line>
        get() {
            if (kind == Kind.REMOVED) return emptyList()
            val old = before?.description ?: ""
            val next = after?.description ?: ""
            if (kind != Kind.ADDED && old == next) return emptyList()
            val out = mutableListOf<Line>()
            if (kind != Kind.ADDED && old.isNotEmpty()) out.add(Line(added = false, text = old))
            if (next.isNotEmpty()) out.add(Line(added = true, text = next))
            return out
        }

    /** Parameter diff lines formatted as `name: type`. */
    val parameterLines: List<Line>
        get() = when (kind) {
            Kind.REMOVED -> emptyList()
            Kind.ADDED -> {
                val now = parameters(after?.inputSchema)
                if (now.isEmpty()) {
                    emptyList()
                } else {
                    listOf(Line(added = true, text = now.joinToString(", ") { "${it.first}: ${it.second}" }))
                }
            }
            Kind.CHANGED -> {
                val was = parameters(before?.inputSchema).toMap()
                val now = parameters(after?.inputSchema).toMap()
                val allNames = (was.keys + now.keys).sorted()
                val out = mutableListOf<Line>()
                for (paramName in allNames) {
                    val oldType = was[paramName]
                    val newType = now[paramName]
                    if (oldType == newType) continue
                    if (oldType != null) out.add(Line(added = false, text = "$paramName: $oldType"))
                    if (newType != null) out.add(Line(added = true, text = "$paramName: $newType"))
                }
                out
            }
        }

    companion object {
        /** Extracts sorted top-level `(propertyName, typeText)` pairs from a JSON schema. */
        fun parameters(schema: JsonElement?): List<Pair<String, String>> {
            val props = (schema as? JsonObject)?.get("properties") as? JsonObject ?: return emptyList()
            return props.keys.sorted().map { key -> key to typeText(props[key]) }
        }

        /** Human-readable representation of a JSON schema property's type. */
        fun typeText(schema: JsonElement?): String {
            val obj = schema as? JsonObject ?: return "any"
            val enumValues = obj["enum"] as? JsonArray
            if (enumValues != null && enumValues.isNotEmpty()) {
                return enumValues.joinToString(" | ") { literal(it) }
            }
            val constValue = obj["const"]
            if (constValue != null) {
                return literal(constValue)
            }
            for (unionKey in listOf("anyOf", "oneOf")) {
                val options = obj[unionKey] as? JsonArray
                if (options != null && options.isNotEmpty()) {
                    return options.joinToString(" | ") { typeText(it) }
                }
            }
            val ref = obj.str("\$ref")
            if (ref != null) {
                return ref.substringAfterLast('/').ifEmpty { ref }
            }
            return when (val typeEl = obj["type"]) {
                is JsonPrimitive -> {
                    val raw = typeEl.takeIf { it.isString }?.content
                    when (raw) {
                        "array" -> "${typeText(obj["items"])}[]"
                        null -> if (obj.containsKey("properties")) "object" else "any"
                        else -> raw
                    }
                }
                is JsonArray -> {
                    val types = typeEl.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
                    if (types.isNotEmpty()) types.joinToString(" | ") else "any"
                }
                else -> if (obj.containsKey("properties")) "object" else "any"
            }
        }

        private fun literal(value: JsonElement): String = when (value) {
            is JsonNull -> "null"
            is JsonPrimitive -> when {
                value.isString -> "\"${value.content}\""
                value.booleanOrNull != null -> value.booleanOrNull.toString()
                value.longOrNull != null -> value.longOrNull.toString()
                value.doubleOrNull != null -> value.doubleOrNull.toString()
                else -> value.content
            }
            else -> "…"
        }
    }
}

/** Parsed payload for a host `market.mcpToolsChanged` event. */
data class SessionMcpToolsChange(
    val serverId: String,
    /** Null once no tools differ from the accepted set. */
    val changes: SessionMcpToolChanges?,
) {
    companion object {
        fun fromEvent(event: JsonElement?): SessionMcpToolsChange? {
            val obj = event as? JsonObject ?: return null
            if (obj.str("type") != "market.mcpToolsChanged") return null
            val serverId = obj.str("serverId") ?: return null
            val rawChanges = obj["changes"]
            val parsedChanges = if (rawChanges != null && rawChanges !is JsonNull) {
                runCatching { ModelJson.decodeFromJsonElement<SessionMcpToolChanges>(rawChanges) }.getOrNull()
                    ?: return null
            } else {
                null
            }
            return SessionMcpToolsChange(serverId = serverId, changes = parsedChanges)
        }
    }
}

/** One tool of an MCP server returned by `market.mcpInsight`. */
@Serializable
data class SessionMcpToolInfo(
    val name: String,
    val summary: String = "",
    @Serializable(with = FlexibleIntSerializer::class)
    val bytes: Int = 0,
    /** Semantic tags such as `read-only`, `changes`, or `deletes`. */
    val tags: List<String> = emptyList(),
    val off: Boolean = false,
    /** `added` or `changed` since accepted, if modified. */
    val change: String? = null,
    /** True while held back from agents pending acceptance. */
    val held: Boolean? = null,
) {
    val id: String get() = name
    val isHeld: Boolean get() = held == true
}

/** Context token cost carried by one agent for a server, from `market.mcpInsight`. */
@Serializable
data class SessionMcpAgentCost(
    val agentId: String,
    /** `full`, `names`, or `gateway`. */
    val carry: String = "full",
    @Serializable(with = FlexibleIntSerializer::class)
    val tokens: Int = 0,
)

/** Per-server insight returned by `market.mcpInsight` (tools, tags, and agent context cost). */
@Serializable
data class SessionMcpServerInsight(
    val serverId: String,
    /** Null until the server has listed its tools at least once. */
    val tools: List<SessionMcpToolInfo>? = null,
    val agents: List<SessionMcpAgentCost> = emptyList(),
)

/** Lightweight representation of a `market.mcpCheckChanged` check payload. */
@Serializable(with = SessionMcpCheckStateSerializer::class)
sealed class SessionMcpCheckState {
    data object Checking : SessionMcpCheckState()
    data class Connected(
        val tools: Int,
        val startMs: Double = 0.0,
        val initializeMs: Double = 0.0,
        val toolsMs: Double = 0.0,
    ) : SessionMcpCheckState()

    data object NeedsSignIn : SessionMcpCheckState()
    data object ProjectOnly : SessionMcpCheckState()
    data class Error(
        val reason: String = "exited",
        val step: String? = null,
        val seconds: Double? = null,
        val status: Int? = null,
        val detail: String? = null,
    ) : SessionMcpCheckState()

    data class Other(val state: String) : SessionMcpCheckState()
}

private object SessionMcpCheckStateSerializer : KSerializer<SessionMcpCheckState> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("SessionMcpCheckState")

    override fun serialize(encoder: Encoder, value: SessionMcpCheckState) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SessionMcpCheckState only supports JSON encoding")
        val obj = when (value) {
            SessionMcpCheckState.Checking -> buildJsonObject { put("state", "checking") }
            is SessionMcpCheckState.Connected -> buildJsonObject {
                put("state", "connected")
                put("tools", value.tools)
                put("startMs", value.startMs)
                put("initializeMs", value.initializeMs)
                put("toolsMs", value.toolsMs)
            }
            SessionMcpCheckState.NeedsSignIn -> buildJsonObject { put("state", "needs-sign-in") }
            SessionMcpCheckState.ProjectOnly -> buildJsonObject { put("state", "project-only") }
            is SessionMcpCheckState.Error -> buildJsonObject {
                put("state", "error")
                put("reason", value.reason)
                value.step?.let { put("step", it) }
                value.seconds?.let { put("seconds", it) }
                value.status?.let { put("status", it) }
                value.detail?.let { put("detail", it) }
            }
            is SessionMcpCheckState.Other -> buildJsonObject { put("state", value.state) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SessionMcpCheckState {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SessionMcpCheckState only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: return SessionMcpCheckState.Other("unknown")
        return when (val state = obj.str("state") ?: "") {
            "checking" -> SessionMcpCheckState.Checking
            "connected" -> SessionMcpCheckState.Connected(
                tools = obj.flexInt("tools") ?: 0,
                startMs = obj.double("startMs") ?: 0.0,
                initializeMs = obj.double("initializeMs") ?: 0.0,
                toolsMs = obj.double("toolsMs") ?: 0.0,
            )
            "needs-sign-in" -> SessionMcpCheckState.NeedsSignIn
            "project-only" -> SessionMcpCheckState.ProjectOnly
            "error" -> SessionMcpCheckState.Error(
                reason = obj.str("reason") ?: "exited",
                step = obj.str("step"),
                seconds = obj.double("seconds"),
                status = obj.flexInt("status"),
                detail = obj.str("detail"),
            )
            else -> SessionMcpCheckState.Other(state)
        }
    }
}

/** One MCP server attached to a session, returned by `sessions.mcpServers`. */
@Serializable(with = SessionMcpServerSerializer::class)
data class SessionMcpServer(
    val serverId: String,
    val name: String,
    val title: String = name,
    /** Remote server URL whose site icon represents it; null for local command servers. */
    val site: String? = null,
    val state: SessionMcpRunState = SessionMcpRunState.Other,
    /** Tool count exposed to the agent once listed. */
    val tools: Int? = null,
    /** Estimated context tokens per turn for its tools once listed. */
    val tokens: Int? = null,
    /** Turned off for this session alone. */
    val off: Boolean = false,
    /** Routed through Kettu for this session (can be reconnected or toggled off/on here). */
    val routed: Boolean = false,
    /** Declared in the project folder itself; has no library server page. */
    val project: Boolean = false,
    /** Unaccepted tool changes for this server, if any. */
    val changes: SessionMcpToolChanges? = null,
) {
    val id: String get() = serverId

    /** Held tool changes on a project-scoped server, reviewed directly from Session info. */
    val heldChanges: SessionMcpToolChanges?
        get() = if (project && changes?.holds == true) changes else null
}

private object SessionMcpServerSerializer : KSerializer<SessionMcpServer> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("SessionMcpServer")

    override fun serialize(encoder: Encoder, value: SessionMcpServer) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SessionMcpServer only supports JSON encoding")
        val obj = buildJsonObject {
            put("serverId", value.serverId)
            put("name", value.name)
            put("title", value.title)
            value.site?.let { put("site", it) }
            put("state", ModelJson.encodeToJsonElement(value.state))
            value.tools?.let { put("tools", it) }
            value.tokens?.let { put("tokens", it) }
            put("off", value.off)
            put("routed", value.routed)
            put("project", value.project)
            value.changes?.let { put("changes", ModelJson.encodeToJsonElement(it)) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SessionMcpServer {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SessionMcpServer only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("SessionMcpServer must be a JSON object")
        val serverId = obj.str("serverId") ?: throw SerializationException("SessionMcpServer missing serverId")
        val name = obj.str("name") ?: throw SerializationException("SessionMcpServer missing name")
        val title = obj.str("title") ?: name
        val site = obj.str("site")
        val state = obj["state"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<SessionMcpRunState>(it) }.getOrNull()
        } ?: SessionMcpRunState.Other
        val tools = obj.flexInt("tools")
        val tokens = obj.flexInt("tokens")
        val off = obj.bool("off") ?: false
        val routed = obj.bool("routed") ?: false
        val project = obj.bool("project") ?: false
        val changes = obj["changes"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<SessionMcpToolChanges>(it) }.getOrNull()
        }
        return SessionMcpServer(
            serverId = serverId,
            name = name,
            title = title,
            site = site,
            state = state,
            tools = tools,
            tokens = tokens,
            off = off,
            routed = routed,
            project = project,
            changes = changes,
        )
    }
}

/** Action sent to `sessions.mcpServer` for a routed session MCP server. */
enum class SessionMcpAction(val rawValue: String) {
    RECONNECT("reconnect"),
    OFF("off"),
    ON("on"),
}

/** Formats a session MCP token count in thousands with one decimal (`312 -> "0.3k"`, `1200 -> "1.2k"`). */
fun formatSessionMcpTokens(count: Int, locale: Locale = Locale.US): String =
    String.format(locale, "%.1fk", count.toDouble() / 1000.0)

/**
 * In-thread proposal card for an agent adding a server to Kettu's MCP library or toggling library
 * server switches (`kind = "mcp_change"`). Applies directly in Full access mode.
 */
@Serializable(with = McpChangeEntrySerializer::class)
data class McpChangeEntry(
    val id: String,
    val action: Action,
    /** Proposed server specification when `action == Action.ADD`. */
    val server: Server? = null,
    /** Proposed switches applied atomically when `action == Action.SWITCH`. */
    val items: List<Switch> = emptyList(),
    /** True when the host recorded a non-empty `restore` snapshot enabling Undo. */
    val undoable: Boolean = false,
    /** Expiry timestamp in host milliseconds when an unanswered card closes as declined. */
    val expiresAt: Double,
    /** Null while awaiting user decision. */
    val outcome: Outcome? = null,
    /** Paired device that answered; null when answered on the host itself. */
    val device: FromDevice? = null,
) {
    @Serializable
    enum class Action(val rawValue: String) {
        @SerialName("add") ADD("add"),
        @SerialName("switch") SWITCH("switch"),
    }

    /** An environment variable or HTTP header key (secret values are never sent over the wire). */
    @Serializable
    data class Value(
        val name: String,
        val state: State,
        /** Environment reference such as `${GITHUB_TOKEN}` when `state == State.REFERENCE`. */
        val reference: String? = null,
    ) {
        @Serializable
        enum class State(val rawValue: String) {
            @SerialName("reference") REFERENCE("reference"),
            @SerialName("unset") UNSET("unset"),
            @SerialName("fixed") FIXED("fixed"),
        }
    }

    /** Proposed MCP server specification shown on an Add card. */
    @Serializable(with = McpChangeServerSerializer::class)
    data class Server(
        val serverId: String,
        val name: String,
        val title: String,
        /** `stdio` for a local command, `http` for a remote server. */
        val type: String,
        /** Remote transport (`streamable-http` or `sse`); null for local commands. */
        val transport: String? = null,
        /** Command line or URL with secret-like segments masked by the host. */
        val target: String,
        /** Whether Kettu signs in via OAuth; null if the remote endpoint could not be probed. */
        val oauth: Boolean? = null,
        val values: List<Value> = emptyList(),
        /** Target agent IDs; null means every agent (`"all"` on the wire). */
        val agents: List<String>? = null,
    ) {
        val remote: Boolean get() = type == "http"
    }

    /** Scope affected by a single MCP switch. */
    @Serializable(with = McpChangeTargetSerializer::class)
    sealed class Target {
        data object Server : Target()
        data class Agent(val agentId: String) : Target()
        data class Project(val path: String) : Target()
        data class Tool(val tool: String) : Target()
    }

    /** One proposed switch transition with its server display title. */
    @Serializable
    data class Switch(
        val serverId: String,
        val title: String,
        val target: Target,
        val from: Boolean,
        val to: Boolean,
    )

    /** Result of the post-addition connection check. */
    sealed class Check {
        data class Connected(val tools: Int) : Check()
        data object NeedsSignIn : Check()
        data object ProjectOnly : Check()
        data class Error(val reason: String) : Check()
    }

    /** Final settled outcome of an `mcp_change` card. */
    sealed class Outcome {
        data class Done(
            val check: Check? = null,
            val undone: Boolean = false,
            val stale: Boolean = false,
        ) : Outcome()

        data object Declined : Outcome()
        data object Expired : Outcome()
        data object Ended : Outcome()
        data class Failed(val message: String = "") : Outcome()
    }

    /** Client answer sent to `market.answerMcpChange`. */
    enum class Decision(val rawValue: String) {
        CONFIRM("confirm"),
        DECLINE("decline"),
    }

    /** True when every switch in this change turns something on. */
    val turnsOn: Boolean get() = items.all { it.to }

    /** True when the completed switches can still be rolled back via `market.undoMcpChange`. */
    val canUndo: Boolean
        get() {
            if (action != Action.SWITCH || !undoable) return false
            val done = outcome as? Outcome.Done ?: return false
            return !done.undone && !done.stale
        }
}

private object McpChangeServerSerializer : KSerializer<McpChangeEntry.Server> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("McpChangeEntry.Server")

    override fun serialize(encoder: Encoder, value: McpChangeEntry.Server) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("McpChangeEntry.Server only supports JSON encoding")
        val obj = buildJsonObject {
            put("serverId", value.serverId)
            put("name", value.name)
            put("title", value.title)
            put("type", value.type)
            value.transport?.let { put("transport", it) }
            put("target", value.target)
            value.oauth?.let { put("oauth", it) }
            put("values", ModelJson.encodeToJsonElement(value.values))
            if (value.agents != null) {
                put("agents", JsonArray(value.agents.map { JsonPrimitive(it) }))
            } else {
                put("agents", JsonPrimitive("all"))
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): McpChangeEntry.Server {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("McpChangeEntry.Server only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("McpChangeEntry.Server must be a JSON object")
        val serverId = obj.str("serverId") ?: throw SerializationException("Missing serverId")
        val name = obj.str("name") ?: throw SerializationException("Missing name")
        val title = obj.str("title") ?: throw SerializationException("Missing title")
        val type = obj.str("type") ?: throw SerializationException("Missing type")
        val target = obj.str("target") ?: throw SerializationException("Missing target")
        val values = obj["values"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<List<McpChangeEntry.Value>>(it) }.getOrNull()
        } ?: emptyList()
        val agents = when (val agentsEl = obj["agents"]) {
            is JsonArray -> agentsEl.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
            else -> null
        }
        return McpChangeEntry.Server(
            serverId = serverId,
            name = name,
            title = title,
            type = type,
            transport = obj.str("transport"),
            target = target,
            oauth = obj.bool("oauth"),
            values = values,
            agents = agents,
        )
    }
}

private object McpChangeTargetSerializer : KSerializer<McpChangeEntry.Target> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("McpChangeEntry.Target")

    override fun serialize(encoder: Encoder, value: McpChangeEntry.Target) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("McpChangeEntry.Target only supports JSON encoding")
        val obj = when (value) {
            McpChangeEntry.Target.Server -> buildJsonObject { put("kind", "server") }
            is McpChangeEntry.Target.Agent -> buildJsonObject {
                put("kind", "agent")
                put("agentId", value.agentId)
            }
            is McpChangeEntry.Target.Project -> buildJsonObject {
                put("kind", "project")
                put("path", value.path)
            }
            is McpChangeEntry.Target.Tool -> buildJsonObject {
                put("kind", "tool")
                put("tool", value.tool)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): McpChangeEntry.Target {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("McpChangeEntry.Target only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("McpChangeEntry.Target must be a JSON object")
        return when (val kind = obj.str("kind")) {
            "server" -> McpChangeEntry.Target.Server
            "agent" -> McpChangeEntry.Target.Agent(
                obj.str("agentId") ?: throw SerializationException("Missing agentId"),
            )
            "project" -> McpChangeEntry.Target.Project(
                obj.str("path") ?: throw SerializationException("Missing path"),
            )
            "tool" -> McpChangeEntry.Target.Tool(
                obj.str("tool") ?: "",
            )
            else -> McpChangeEntry.Target.Server
        }
    }
}

private object McpChangeEntrySerializer : KSerializer<McpChangeEntry> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("McpChangeEntry")

    override fun serialize(encoder: Encoder, value: McpChangeEntry) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("McpChangeEntry only supports JSON encoding")
        val obj = buildJsonObject {
            put("id", value.id)
            put("action", value.action.rawValue)
            value.server?.let { put("server", ModelJson.encodeToJsonElement(it)) }
            put("items", ModelJson.encodeToJsonElement(value.items))
            if (value.undoable) {
                put("restore", JsonArray(listOf(JsonObject(emptyMap()))))
            } else {
                put("restore", JsonNull)
            }
            put("expiresAt", value.expiresAt)
            value.outcome?.let { put("outcome", encodeOutcome(it)) }
            value.device?.let { put("device", ModelJson.encodeToJsonElement(it)) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): McpChangeEntry {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("McpChangeEntry only supports JSON decoding")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("McpChangeEntry must be a JSON object")
        val id = obj.str("id") ?: throw SerializationException("McpChangeEntry missing id")
        val action = obj["action"]?.let {
            runCatching { ModelJson.decodeFromJsonElement<McpChangeEntry.Action>(it) }.getOrNull()
        } ?: McpChangeEntry.Action.SWITCH
        val server = obj["server"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<McpChangeEntry.Server>(it) }.getOrNull()
        }
        val items = obj["items"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<List<McpChangeEntry.Switch>>(it) }.getOrNull()
        } ?: emptyList()
        val restoreEl = obj["restore"]
        val undoable = restoreEl is JsonArray && restoreEl.isNotEmpty()
        val expiresAt = obj.double("expiresAt") ?: 0.0
        val device = obj["device"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<FromDevice>(it) }.getOrNull()
        }
        val outcome = obj["outcome"]?.takeIf { it !is JsonNull }?.let { decodeOutcome(it) }
        return McpChangeEntry(
            id = id,
            action = action,
            server = server,
            items = items,
            undoable = undoable,
            expiresAt = expiresAt,
            outcome = outcome,
            device = device,
        )
    }

    private fun decodeOutcome(element: JsonElement): McpChangeEntry.Outcome {
        val obj = element as? JsonObject
            ?: throw SerializationException("McpChangeEntry.Outcome must be a JSON object")
        return when (val kind = obj.str("kind")) {
            "done" -> {
                val checkEl = obj["check"]?.takeIf { it !is JsonNull }
                val check = checkEl?.let { decodeCheck(it) }
                McpChangeEntry.Outcome.Done(
                    check = check,
                    undone = obj.bool("undone") == true,
                    stale = obj.bool("stale") == true,
                )
            }
            "declined" -> McpChangeEntry.Outcome.Declined
            "expired" -> McpChangeEntry.Outcome.Expired
            "ended" -> McpChangeEntry.Outcome.Ended
            "failed" -> McpChangeEntry.Outcome.Failed(message = obj.str("message") ?: "")
            else -> McpChangeEntry.Outcome.Ended
        }
    }

    private fun decodeCheck(element: JsonElement): McpChangeEntry.Check? {
        val obj = element as? JsonObject ?: return null
        return when (val state = obj.str("state")) {
            "connected" -> McpChangeEntry.Check.Connected(tools = obj.flexInt("tools") ?: 0)
            "needs-sign-in" -> McpChangeEntry.Check.NeedsSignIn
            "project-only" -> McpChangeEntry.Check.ProjectOnly
            "error" -> McpChangeEntry.Check.Error(reason = obj.str("reason") ?: "")
            else -> null
        }
    }

    private fun encodeOutcome(outcome: McpChangeEntry.Outcome): JsonObject = when (outcome) {
        is McpChangeEntry.Outcome.Done -> buildJsonObject {
            put("kind", "done")
            outcome.check?.let { put("check", encodeCheck(it)) }
            if (outcome.undone) put("undone", true)
            if (outcome.stale) put("stale", true)
        }
        McpChangeEntry.Outcome.Declined -> buildJsonObject { put("kind", "declined") }
        McpChangeEntry.Outcome.Expired -> buildJsonObject { put("kind", "expired") }
        McpChangeEntry.Outcome.Ended -> buildJsonObject { put("kind", "ended") }
        is McpChangeEntry.Outcome.Failed -> buildJsonObject {
            put("kind", "failed")
            put("message", outcome.message)
        }
    }

    private fun encodeCheck(check: McpChangeEntry.Check): JsonObject = when (check) {
        is McpChangeEntry.Check.Connected -> buildJsonObject {
            put("state", "connected")
            put("tools", check.tools)
        }
        McpChangeEntry.Check.NeedsSignIn -> buildJsonObject { put("state", "needs-sign-in") }
        McpChangeEntry.Check.ProjectOnly -> buildJsonObject { put("state", "project-only") }
        is McpChangeEntry.Check.Error -> buildJsonObject {
            put("state", "error")
            put("reason", check.reason)
        }
    }
}
