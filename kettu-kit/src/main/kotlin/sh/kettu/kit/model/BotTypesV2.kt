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
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.long
import sh.kettu.kit.core.str
import sh.kettu.kit.core.strVal
import java.util.Locale

// ============================================================================
// Bots v2 domain models: unified resource grants, Managed SSH, multi-chat,
// code delivery, collaboration & notify, 1:1 external channels & group
// moderation, webhooks, Bot space & external memory proposals, and 8 new
// bot_* thread entry payloads.
// ============================================================================

// ----------------------------------------------------------------------------
// Unified resource grants and Managed SSH servers
// ----------------------------------------------------------------------------

/** Permission level granted to a Bot for a project, folder, or entire computer (lowest to highest). */
@Serializable(with = BotGrantLevelSerializer::class)
enum class BotGrantLevel(val rawValue: String, val rank: Int) {
    READ("read", 0),
    WRITE("write", 1),
    COMMANDS("commands", 2),
    FULL("full", 3);

    companion object {
        fun fromRaw(raw: String?): BotGrantLevel =
            entries.firstOrNull { it.rawValue == raw } ?: READ

        /** Returns levels at or below [ceiling] (e.g., channels and webhooks cap at [COMMANDS]). */
        fun upTo(ceiling: BotGrantLevel): List<BotGrantLevel> =
            entries.filter { it.rank <= ceiling.rank }

        fun minLevel(a: BotGrantLevel, b: BotGrantLevel): BotGrantLevel =
            if (a.rank <= b.rank) a else b

        fun maxLevel(a: BotGrantLevel, b: BotGrantLevel): BotGrantLevel =
            if (a.rank >= b.rank) a else b
    }
}

private object BotGrantLevelSerializer : KSerializer<BotGrantLevel> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotGrantLevel", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotGrantLevel) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotGrantLevel =
        BotGrantLevel.fromRaw(decoder.decodeString())
}

/** Permission level granted to a Bot for a Kettu-managed SSH server. */
@Serializable(with = BotSshGrantLevelSerializer::class)
enum class BotSshGrantLevel(val rawValue: String, val rank: Int) {
    READ("read", 0),
    EXEC("exec", 1);

    companion object {
        fun fromRaw(raw: String?): BotSshGrantLevel =
            entries.firstOrNull { it.rawValue == raw } ?: READ
    }
}

private object BotSshGrantLevelSerializer : KSerializer<BotSshGrantLevel> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotSshGrantLevel", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotSshGrantLevel) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotSshGrantLevel =
        BotSshGrantLevel.fromRaw(decoder.decodeString())
}

/** Folder access level for legacy `authorizedHosts.extraFolders` records. */
@Serializable(with = BotFolderAccessSerializer::class)
enum class BotFolderAccess(val rawValue: String) {
    READ("read"),
    WRITE("write");

    companion object {
        fun fromRaw(raw: String?): BotFolderAccess =
            entries.firstOrNull { it.rawValue == raw } ?: READ
    }
}

private object BotFolderAccessSerializer : KSerializer<BotFolderAccess> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotFolderAccess", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotFolderAccess) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotFolderAccess =
        BotFolderAccess.fromRaw(decoder.decodeString())
}

/** Non-project folder record authorized under `authorizedHosts.extraFolders`. */
@Serializable
data class BotAuthorizedFolder(
    val path: String,
    val name: String? = null,
    val access: BotFolderAccess = BotFolderAccess.READ,
) {
    fun toJsonObject(): JsonObject = buildJsonObject {
        put("path", path)
        if (name != null) put("name", name)
        put("access", access.rawValue)
    }
}

/** Result returned by `bots.checkFolder` when validating a local or remote directory path. */
@Serializable(with = BotCheckFolderResultSerializer::class)
sealed class BotCheckFolderResult {
    data class Ok(val path: String, val name: String) : BotCheckFolderResult()
    data class Denied(val code: String, val reason: String) : BotCheckFolderResult()
}

private object BotCheckFolderResultSerializer : KSerializer<BotCheckFolderResult> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("BotCheckFolderResult")

    override fun serialize(encoder: Encoder, value: BotCheckFolderResult) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("BotCheckFolderResult supports JSON encoding only")
        val obj = when (value) {
            is BotCheckFolderResult.Ok -> buildJsonObject {
                put("ok", true)
                put("path", value.path)
                put("name", value.name)
            }
            is BotCheckFolderResult.Denied -> buildJsonObject {
                put("ok", false)
                put("code", value.code)
                put("reason", value.reason)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): BotCheckFolderResult {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("BotCheckFolderResult supports JSON decoding only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: return BotCheckFolderResult.Denied("check_failed", "")
        return if (obj.bool("ok") == true) {
            BotCheckFolderResult.Ok(
                path = obj.str("path") ?: "",
                name = obj.str("name") ?: "",
            )
        } else {
            BotCheckFolderResult.Denied(
                code = obj.str("code") ?: "check_failed",
                reason = obj.str("reason") ?: "",
            )
        }
    }
}

/** Unified resource grant for a Bot: project, plain folder, entire computer, managed SSH server, or persistent MCP tool. */
@Serializable(with = BotGrantSerializer::class)
sealed class BotGrant {
    data class Project(
        val hostId: String? = null,
        val hostName: String? = null,
        val path: String,
        val name: String? = null,
        val level: BotGrantLevel = BotGrantLevel.READ,
    ) : BotGrant()

    data class Folder(
        val hostId: String? = null,
        val hostName: String? = null,
        val path: String,
        val name: String? = null,
        val level: BotGrantLevel = BotGrantLevel.READ,
    ) : BotGrant()

    data class Computer(
        val hostId: String? = null,
        val hostName: String? = null,
        val level: BotGrantLevel = BotGrantLevel.READ,
    ) : BotGrant()

    data class Ssh(
        val serverId: String,
        val name: String? = null,
        val level: BotSshGrantLevel = BotSshGrantLevel.READ,
    ) : BotGrant()

    /** Persistent Bot-scoped authorization for one concrete MCP tool (`server` + exact `tool`). */
    data class McpTool(
        val server: String,
        val tool: String,
        val grantedAt: Long? = null,
    ) : BotGrant()

    val id: String
        get() = when (this) {
            is Project -> "project:${hostId ?: "__self__"}:$path"
            is Folder -> "folder:${hostId ?: "__self__"}:$path"
            is Computer -> "computer:${hostId ?: "__self__"}"
            is Ssh -> "ssh:$serverId"
            is McpTool -> "mcp_tool:$server\u0000$tool"
        }

    /** True when this grant targets a computer, registered project, or folder (as opposed to SSH or MCP tool). */
    val isPlaceGrant: Boolean
        get() = this is Project || this is Folder || this is Computer

    /** Primary human-readable label for this granted resource. */
    val displayName: String
        get() = when (this) {
            is Project -> name?.takeIf { it.isNotEmpty() } ?: lastPathComponent(path)
            is Folder -> name?.takeIf { it.isNotEmpty() } ?: lastPathComponent(path)
            is Computer -> hostName?.takeIf { it.isNotEmpty() } ?: hostId.orEmpty()
            is Ssh -> name?.takeIf { it.isNotEmpty() } ?: serverId
            is McpTool -> if (server.isNotBlank()) "$server · $tool" else tool
        }

    val isFullAccess: Boolean
        get() = when (this) {
            is Project -> level == BotGrantLevel.FULL
            is Folder -> level == BotGrantLevel.FULL
            is Computer -> level == BotGrantLevel.FULL
            is Ssh -> false
            is McpTool -> false
        }

    fun withLevel(level: BotGrantLevel): BotGrant = when (this) {
        is Project -> copy(level = level)
        is Folder -> copy(level = level)
        is Computer -> copy(level = level)
        is Ssh -> this
        is McpTool -> this
    }

    fun withSshLevel(level: BotSshGrantLevel): BotGrant = when (this) {
        is Ssh -> copy(level = level)
        else -> this
    }

    /** Serializes with explicit JSON null for `hostId` when targeting the local Home Host. */
    fun toJsonObject(): JsonObject = when (this) {
        is Project -> buildJsonObject {
            put("kind", "project")
            if (hostId == null) put("hostId", JsonNull) else put("hostId", hostId)
            if (hostName != null) put("hostName", hostName)
            put("path", path)
            if (name != null) put("name", name)
            put("level", level.rawValue)
        }
        is Folder -> buildJsonObject {
            put("kind", "folder")
            if (hostId == null) put("hostId", JsonNull) else put("hostId", hostId)
            if (hostName != null) put("hostName", hostName)
            put("path", path)
            if (name != null) put("name", name)
            put("level", level.rawValue)
        }
        is Computer -> buildJsonObject {
            put("kind", "computer")
            if (hostId == null) put("hostId", JsonNull) else put("hostId", hostId)
            if (hostName != null) put("hostName", hostName)
            put("level", level.rawValue)
        }
        is Ssh -> buildJsonObject {
            put("kind", "ssh")
            put("serverId", serverId)
            if (name != null) put("name", name)
            put("level", level.rawValue)
        }
        is McpTool -> buildJsonObject {
            put("kind", "mcp_tool")
            put("server", server)
            put("tool", tool)
            if (grantedAt != null) put("grantedAt", grantedAt)
        }
    }

    companion object {
        /** Merges [added] into [current], replacing earlier grants that share the same resource [id] while preserving all unrelated grants (including [McpTool]). */
        fun merging(current: List<BotGrant>, added: List<BotGrant>): List<BotGrant> {
            val result = ArrayList<BotGrant>(current.size + added.size)
            val indexById = HashMap<String, Int>()
            for (grant in current + added) {
                val existing = indexById[grant.id]
                if (existing != null) {
                    result[existing] = grant
                } else {
                    indexById[grant.id] = result.size
                    result.add(grant)
                }
            }
            return result
        }

        /** Updates the grant matching [updated.id] in [current] while preserving every other grant (including [McpTool]). */
        fun updating(current: List<BotGrant>, updated: BotGrant): List<BotGrant> =
            current.map { if (it.id == updated.id) updated else it }

        /** Removes the grant matching [targetId] from [current] while preserving every other grant (including [McpTool]). */
        fun removing(current: List<BotGrant>, targetId: String): List<BotGrant> =
            current.filterNot { it.id == targetId }

        private fun lastPathComponent(path: String): String {
            val trimmed = path.trimEnd('/', '\\')
            if (trimmed.isEmpty()) return path
            val sepIdx = maxOf(trimmed.lastIndexOf('/'), trimmed.lastIndexOf('\\'))
            return if (sepIdx >= 0 && sepIdx < trimmed.lastIndex) trimmed.substring(sepIdx + 1) else trimmed
        }
    }
}

internal object BotGrantSerializer : KSerializer<BotGrant> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("BotGrant")

    override fun serialize(encoder: Encoder, value: BotGrant) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("BotGrant supports JSON encoding only")
        jsonEncoder.encodeJsonElement(value.toJsonObject())
    }

    override fun deserialize(decoder: Decoder): BotGrant {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("BotGrant supports JSON decoding only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("BotGrant must be a JSON object")
        val kind = obj.str("kind") ?: throw SerializationException("BotGrant missing kind")
        return when (kind) {
            "project" -> BotGrant.Project(
                hostId = obj.str("hostId"),
                hostName = obj.str("hostName"),
                path = obj.str("path") ?: "",
                name = obj.str("name"),
                level = BotGrantLevel.fromRaw(obj.str("level")),
            )
            "folder" -> BotGrant.Folder(
                hostId = obj.str("hostId"),
                hostName = obj.str("hostName"),
                path = obj.str("path") ?: "",
                name = obj.str("name"),
                level = BotGrantLevel.fromRaw(obj.str("level")),
            )
            "computer" -> BotGrant.Computer(
                hostId = obj.str("hostId"),
                hostName = obj.str("hostName"),
                level = BotGrantLevel.fromRaw(obj.str("level")),
            )
            "ssh" -> BotGrant.Ssh(
                serverId = obj.str("serverId") ?: "",
                name = obj.str("name"),
                level = BotSshGrantLevel.fromRaw(obj.str("level")),
            )
            "mcp_tool" -> BotGrant.McpTool(
                server = obj.str("server")?.trim().orEmpty(),
                tool = obj.str("tool")?.trim().orEmpty(),
                grantedAt = obj.long("grantedAt")
                    ?: obj.double("grantedAt")?.takeIf { it.isFinite() && it >= 0.0 }?.toLong(),
            )
            else -> throw SerializationException("Unknown BotGrant kind: $kind")
        }
    }
}

/** Tolerant serializer for nullable `List<BotGrant>` that drops unknown grant kinds gracefully. */
internal object TolerantBotGrantListSerializer : KSerializer<List<BotGrant>> {
    private val delegate = kotlinx.serialization.builtins.ListSerializer(BotGrantSerializer)
    override val descriptor: SerialDescriptor = delegate.descriptor

    override fun serialize(encoder: Encoder, value: List<BotGrant>) =
        delegate.serialize(encoder, value)

    override fun deserialize(decoder: Decoder): List<BotGrant> {
        val jsonDecoder = decoder as? JsonDecoder ?: return delegate.deserialize(decoder)
        val arr = jsonDecoder.decodeJsonElement() as? JsonArray ?: return emptyList()
        return arr.mapNotNull { elem ->
            runCatching { ModelJson.decodeFromJsonElement(BotGrantSerializer, elem) }.getOrNull()
        }
    }
}

/** Read-only summary of a Kettu-managed SSH server (never contains private keys or passwords). */
@Serializable
data class ManagedSshServer(
    val id: String,
    val alias: String = "",
    val host: String = "",
    val port: Int = 22,
    val username: String = "",
    val groups: List<String> = emptyList(),
    val tier: Tier = Tier.STANDARD,
    val note: String = "",
    val deletedAt: Double? = null,
) {
    @Serializable(with = ManagedSshTierSerializer::class)
    enum class Tier(val rawValue: String) {
        STANDARD("standard"),
        PRODUCTION("production");

        companion object {
            fun fromRaw(raw: String?): Tier =
                entries.firstOrNull { it.rawValue == raw } ?: STANDARD
        }
    }

    val endpoint: String
        get() = if (port == 22) "$username@$host" else "$username@$host:$port"
}

private object ManagedSshTierSerializer : KSerializer<ManagedSshServer.Tier> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("ManagedSshServerTier", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ManagedSshServer.Tier) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): ManagedSshServer.Tier =
        ManagedSshServer.Tier.fromRaw(decoder.decodeString())
}

/** Safe client snapshot of the host's managed SSH vault (`sshVault.get` / `sshVault.changed`). */
@Serializable
data class SshVaultSnapshot(
    val enabled: Boolean = false,
    val servers: List<ManagedSshServer> = emptyList(),
) {
    /** Active managed servers excluding soft-deleted records. */
    val activeServers: List<ManagedSshServer>
        get() = servers.filter { it.deletedAt == null }

    companion object {
        val EMPTY: SshVaultSnapshot = SshVaultSnapshot()
    }
}

// ----------------------------------------------------------------------------
// Bot multi-chat and native permission modes
// ----------------------------------------------------------------------------

/** Kind of persistent conversation belonging to a Bot. */
@Serializable(with = BotChatKindSerializer::class)
enum class BotChatKind(val rawValue: String) {
    MAIN("main"),
    USER("user"),
    CHANNEL("channel");

    companion object {
        fun fromRaw(raw: String?): BotChatKind =
            entries.firstOrNull { it.rawValue == raw } ?: USER
    }
}

private object BotChatKindSerializer : KSerializer<BotChatKind> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotChatKind", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotChatKind) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotChatKind =
        BotChatKind.fromRaw(decoder.decodeString())
}

/** External channel metadata attached to a channel-backed Bot chat. */
@Serializable
data class BotChatChannel(
    val channelKey: String,
    val connectionId: String? = null,
    val chatId: String,
    val topicId: String? = null,
    val chatTitle: String? = null,
    /** True when this is a direct owner chat with the Bot's dedicated channel bot; otherwise an outside group. */
    val direct: Boolean? = null,
)

/** Persistent conversation owned by a Bot (main, parallel user chat, or external channel chat). */
@Serializable
data class BotChat(
    val id: String,
    val kind: BotChatKind = BotChatKind.USER,
    /** Backing session ID; null while a newly created blank chat has no first message yet. */
    val sessionId: String? = null,
    val title: String = "",
    val archived: Boolean = false,
    val createdAt: Double = 0.0,
    val updatedAt: Double = 0.0,
    /** Per-chat permission level override; inherits the Bot's `chatLevel` or group ceiling when null. */
    val level: BotGrantLevel? = null,
    val channel: BotChatChannel? = null,
    val unread: Boolean? = null,
) {
    /** Eligible to serve as the Bot's default conversation (unarchived and non-channel). */
    val isDefaultCandidate: Boolean
        get() = !archived && (kind == BotChatKind.MAIN || kind == BotChatKind.USER)

    /** True for external group chats (capped by channel ceiling, no Bot handoffs, memory writes require approval). */
    val isOutsideGroup: Boolean
        get() = kind == BotChatKind.CHANNEL && channel?.direct != true
}

/** Optional agent, model, reasoning effort, and native permission mode override when starting a Bot chat. */
@Serializable
data class BotChatStart(
    val agentId: String? = null,
    val model: String? = null,
    val effort: String? = null,
    /** Explicit native permission mode chosen before the first message (e.g., `auto`, `accept-edits`, `full-access`). */
    val mode: String? = null,
) {
    fun toJsonObject(): JsonObject = buildJsonObject {
        if (agentId != null) put("agentId", agentId)
        if (model != null) put("model", model)
        if (effort != null) put("effort", effort)
        if (mode != null) put("mode", mode)
    }
}

/** Native agent permission mode ceiling enforcement and default-mode selection for Bot chats. */
object BotPermissionMode {
    private val rankedModes: Map<String, Map<String, Int>> = mapOf(
        "claude-code" to mapOf(
            "plan" to 1,
            "default" to 1,
            "dontAsk" to 1,
            "acceptEdits" to 2,
            "auto" to 3,
            "bypassPermissions" to 4,
        ),
        "codex" to mapOf(
            "read-only" to 1,
            "workspace-write" to 2,
            "agent" to 3,
            "agent-full-access" to 4,
        ),
        "deepseek" to mapOf(
            "plan" to 1,
            "read-only" to 1,
            "workspace-write" to 2,
            "danger-full-access" to 4,
        ),
        "antigravity" to mapOf(
            "default" to 1,
            "plan" to 1,
            "accept-edits" to 2,
            "auto" to 3,
            "full-access" to 4,
        ),
    )

    private val fullAccessKeywords = listOf("bypass", "full", "yolo", "danger")

    /** Strips any account suffix (e.g., `claude-code~work` -> `claude-code`). */
    fun harness(agentId: String): String =
        agentId.substringBefore('~').lowercase(Locale.ROOT)

    /** True when [mode] represents unconfirmed full access. */
    fun isFullAccess(mode: String): Boolean {
        val lower = mode.lowercase(Locale.ROOT)
        return lower == "bypasspermissions" ||
            lower == "agent-full-access" ||
            lower == "danger-full-access" ||
            lower == "full-access" ||
            fullAccessKeywords.any { lower.contains(it) }
    }

    /** Returns true when native permission [mode] is within the allowed [ceiling] for [agentId]. */
    fun isAllowed(agentId: String, mode: String, ceiling: BotGrantLevel): Boolean {
        if (ceiling == BotGrantLevel.FULL) return true
        if (isFullAccess(mode)) return false
        val table = rankedModes[harness(agentId)]
        if (table != null) {
            val maxRank = when (ceiling) {
                BotGrantLevel.READ -> 1
                BotGrantLevel.WRITE -> 2
                BotGrantLevel.COMMANDS -> 3
                BotGrantLevel.FULL -> 4
            }
            val rank = table[mode]
            return if (rank != null) rank <= maxRank else ceiling != BotGrantLevel.READ
        }
        if (ceiling == BotGrantLevel.READ) {
            val lower = mode.lowercase(Locale.ROOT)
            return lower == "plan" || lower == "read" || lower == "read-only" ||
                lower == "ask" || lower == "default"
        }
        return true
    }

    /** Picks the host-consistent default native permission mode value for an unstarted Bot chat at [level]. */
    fun defaultMode(choices: List<ConfigOption.Choice>, level: BotGrantLevel): String? {
        fun firstMatching(predicate: (String) -> Boolean): String? =
            choices.firstOrNull { predicate(it.value) }?.value

        return when (level) {
            BotGrantLevel.FULL -> firstMatching { isFullAccess(it) }
            BotGrantLevel.COMMANDS -> firstMatching { it == "auto" || it == "agent" }
            BotGrantLevel.WRITE -> firstMatching {
                it == "accept-edits" || it == "acceptEdits" || it == "workspace-write"
            }
            BotGrantLevel.READ -> firstMatching {
                it == "default" || it == "read-only" || it == "ask"
            }
        }
    }
}

/** Result returned by `bots.newChat`. */
@Serializable
data class BotNewChatResult(
    val chatId: String,
    val bot: BotView,
)

// ----------------------------------------------------------------------------
// Collaboration, notifications, provenance, handoffs, grant asks, paused calls
// ----------------------------------------------------------------------------

/** Notification toggles for a Bot. */
@Serializable
data class BotNotify(
    val waiting: Boolean = true,
    val done: Boolean = true,
    val failed: Boolean = true,
) {
    companion object {
        val STANDARD: BotNotify = BotNotify()
    }
}

/** Collaboration and privacy settings for a Bot. */
@Serializable
data class BotCollab(
    val acceptHandoffs: Boolean = true,
    @SerialName("private")
    val isPrivate: Boolean = false,
    val exceptions: List<String> = emptyList(),
) {
    companion object {
        val STANDARD: BotCollab = BotCollab()
    }
}

/** Provenance record describing how a Bot was created (user, another Bot, or a regular session). */
@Serializable
data class BotCreatedBy(
    val kind: Kind = Kind.USER,
    val at: Double = 0.0,
    val botId: String? = null,
    val botName: String? = null,
    val sessionId: String? = null,
    val sessionTitle: String? = null,
    val request: String? = null,
) {
    @Serializable(with = BotCreatedByKindSerializer::class)
    enum class Kind(val rawValue: String) {
        USER("user"),
        BOT("bot"),
        SESSION("session");

        companion object {
            fun fromRaw(raw: String?): Kind =
                entries.firstOrNull { it.rawValue == raw } ?: USER
        }
    }
}

private object BotCreatedByKindSerializer : KSerializer<BotCreatedBy.Kind> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotCreatedByKind", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotCreatedBy.Kind) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotCreatedBy.Kind =
        BotCreatedBy.Kind.fromRaw(decoder.decodeString())
}

/** Proposer metadata carried on a `bot_change` confirmation card, including widened grant indices. */
@Serializable
data class BotProposerInfo(
    val botId: String? = null,
    val botName: String? = null,
    val avatar: BotAvatar? = null,
    val widerGrantIndices: List<Int>? = null,
    val createdBy: BotCreatedBy? = null,
)

/** Lifecycle status of an inter-Bot handoff ticket. */
@Serializable(with = BotHandoffStatusSerializerV2::class)
enum class BotHandoffStatus(val rawValue: String) {
    RUNNING("running"),
    COMPLETED("completed"),
    FAILED("failed");

    companion object {
        fun fromRaw(raw: String?): BotHandoffStatus =
            entries.firstOrNull { it.rawValue == raw } ?: RUNNING
    }
}

private object BotHandoffStatusSerializerV2 : KSerializer<BotHandoffStatus> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotHandoffStatusV2", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotHandoffStatus) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotHandoffStatus =
        BotHandoffStatus.fromRaw(decoder.decodeString())
}

/** Inter-Bot handoff summary shown in task lists and collaboration settings. */
@Serializable
data class BotHandoffView(
    val id: String,
    val fromBotId: String? = null,
    val toBotId: String = "",
    val fromSessionId: String = "",
    val title: String = "",
    val chain: List<String> = emptyList(),
    val status: BotHandoffStatus = BotHandoffStatus.RUNNING,
    val createdAt: Double = 0.0,
    val endedAt: Double? = null,
    val summary: String? = null,
    val error: String? = null,
)

/** Summary of an in-session resource or SSH grant ask awaiting owner approval. */
@Serializable
data class BotGrantAsk(
    val sessionId: String,
    val entryId: String,
    val projectName: String? = null,
    val hostName: String = "",
    val level: BotGrantLevel = BotGrantLevel.READ,
    val expiresAt: Double = 0.0,
    val registerProjectOnly: Boolean = false,
    val ssh: SshAsk? = null,
) {
    @Serializable
    data class SshAsk(
        val alias: String,
        val level: BotSshGrantLevel = BotSshGrantLevel.READ,
    )

    val id: String get() = "$sessionId:$entryId"
}

/** Summary of a queued external group reply awaiting owner review. */
@Serializable
data class BotChannelReplyWait(
    val id: String,
    val chatId: String,
    val sessionId: String,
    val entryId: String,
    val channelKey: String,
    val chatTitle: String = "",
    val createdAt: Double = 0.0,
)

/** Incoming external channel or webhook call held while a Bot is paused. */
@Serializable
data class BotPausedCall(
    val id: String,
    val at: Double = 0.0,
    val source: Source = Source.CHANNEL,
    val channelKey: String? = null,
    val title: String = "",
    val chatTitle: String? = null,
    val text: String = "",
) {
    @Serializable(with = BotPausedCallSourceSerializer::class)
    enum class Source(val rawValue: String) {
        CHANNEL("channel"),
        WEBHOOK("webhook");

        companion object {
            fun fromRaw(raw: String?): Source =
                entries.firstOrNull { it.rawValue == raw } ?: CHANNEL
        }
    }
}

private object BotPausedCallSourceSerializer : KSerializer<BotPausedCall.Source> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotPausedCallSource", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotPausedCall.Source) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotPausedCall.Source =
        BotPausedCall.Source.fromRaw(decoder.decodeString())
}

// ----------------------------------------------------------------------------
// Code delivery (3-state pipeline: auto-progress, 3-way choice, unfinished)
// ----------------------------------------------------------------------------

/** Delivery pipeline step declared by ROLE.md delivery rules. */
@Serializable(with = BotDeliveryStepKindSerializer::class)
enum class BotDeliveryStepKind(val rawValue: String) {
    PUSH("push"),
    PR("pr"),
    CI("ci"),
    MERGE("merge"),
    CLEANUP("cleanup");

    companion object {
        fun fromRaw(raw: String?): BotDeliveryStepKind =
            entries.firstOrNull { it.rawValue == raw } ?: PUSH
    }
}

private object BotDeliveryStepKindSerializer : KSerializer<BotDeliveryStepKind> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotDeliveryStepKind", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotDeliveryStepKind) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotDeliveryStepKind =
        BotDeliveryStepKind.fromRaw(decoder.decodeString())
}

/** Execution state of a single code delivery step. */
@Serializable(with = BotDeliveryStepStateSerializer::class)
enum class BotDeliveryStepState(val rawValue: String) {
    TODO("todo"),
    RUNNING("running"),
    DONE("done"),
    FAILED("failed");

    companion object {
        fun fromRaw(raw: String?): BotDeliveryStepState =
            entries.firstOrNull { it.rawValue == raw } ?: TODO
    }
}

private object BotDeliveryStepStateSerializer : KSerializer<BotDeliveryStepState> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotDeliveryStepState", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotDeliveryStepState) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotDeliveryStepState =
        BotDeliveryStepState.fromRaw(decoder.decodeString())
}

/** Progress detail for a single code delivery step. */
@Serializable
data class BotDeliveryStep(
    val kind: BotDeliveryStepKind,
    val state: BotDeliveryStepState,
    val pr: Int? = null,
    val passed: Int? = null,
    val total: Int? = null,
    val into: String? = null,
)

/** Result of a pre-delivery self-check (e.g., typecheck or unit tests). */
@Serializable
data class BotDeliveryCheck(
    val name: String,
    val ok: Boolean,
    val count: Int? = null,
)

/** Owner choice when ROLE.md does not declare an automatic delivery rule. */
@Serializable(with = BotDeliveryChoiceSerializer::class)
enum class BotDeliveryChoice(val rawValue: String) {
    DISCARD("discard"),
    PUSH_PR("push_pr"),
    MERGE("merge");

    companion object {
        fun fromRaw(raw: String?): BotDeliveryChoice =
            entries.firstOrNull { it.rawValue == raw } ?: PUSH_PR
    }
}

private object BotDeliveryChoiceSerializer : KSerializer<BotDeliveryChoice> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotDeliveryChoice", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotDeliveryChoice) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotDeliveryChoice =
        BotDeliveryChoice.fromRaw(decoder.decodeString())
}

/** Action sent via `bots.deliveryAction` from a delivery card. */
@Serializable(with = BotDeliveryActionSerializer::class)
enum class BotDeliveryAction(val rawValue: String) {
    DISCARD("discard"),
    PUSH_PR("push_pr"),
    MERGE("merge"),
    HOLD("hold"),
    CONTINUE("continue");

    companion object {
        fun fromRaw(raw: String?): BotDeliveryAction? =
            entries.firstOrNull { it.rawValue == raw }
    }
}

private object BotDeliveryActionSerializer : KSerializer<BotDeliveryAction> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotDeliveryAction", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotDeliveryAction) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotDeliveryAction =
        BotDeliveryAction.fromRaw(decoder.decodeString()) ?: BotDeliveryAction.PUSH_PR
}

/** The step of a delivery that failed or stopped short of finishing. */
data class BotDeliveryStuck(
    val step: BotDeliveryStep,
    val failed: Boolean,
)

/** Code delivery state reported by a work session back to its Bot chat. */
@Serializable
data class BotDelivery(
    val summary: String = "",
    val checks: List<BotDeliveryCheck> = emptyList(),
    val checksMs: Double? = null,
    val rule: String? = null,
    val steps: List<BotDeliveryStep> = emptyList(),
    val base: String? = null,
    val added: Int? = null,
    val removed: Int? = null,
    val files: Int? = null,
    val held: Boolean? = null,
    val choice: BotDeliveryChoice? = null,
    val cleanedAt: Double? = null,
    val empty: Boolean? = null,
    val stoppedAt: Double? = null,
    /** When a stuck rule-based delivery is being triaged by the Bot's owning chat via its work report. */
    val triaging: Boolean? = null,
    /** When the user moved on in chat, or its session went back to work, so the delivery stops waiting. */
    val passedAt: Double? = null,
    val reportedAt: Double = 0.0,
) {
    /** True once the `merge` step has completed, even if worktree cleanup is still deferred. */
    val isMerged: Boolean
        get() = steps.any { it.kind == BotDeliveryStepKind.MERGE && it.state == BotDeliveryStepState.DONE }

    /** Pull request number opened by this delivery, from its `pr` step. */
    val prNumber: Int?
        get() = steps.firstOrNull { it.kind == BotDeliveryStepKind.PR }?.pr

    /** True once a pull request has already been opened (completed `pr` step or recorded PR number). */
    val hasPr: Boolean
        get() = steps.any { it.kind == BotDeliveryStepKind.PR && (it.state == BotDeliveryStepState.DONE || it.pr != null) }

    /** Nothing is decided yet: the user has not gone on in chat, the Bot chat is not triaging it, and it is not merged, discarded or cleaned up. */
    private val isOpen: Boolean
        get() = empty != true && choice != BotDeliveryChoice.DISCARD && cleanedAt == null && passedAt == null && triaging != true && !isMerged

    /** The user went on in chat, or its session is back at work, so nothing is answered on it any more. */
    val isPassed: Boolean
        get() = passedAt != null && choice != BotDeliveryChoice.DISCARD && cleanedAt == null && !isMerged

    /**
     * First non-cleanup step that failed, or (once `stoppedAt` is set) remains unfinished while
     * not intentionally held at `merge`. Matches desktop `botDeliveryStuck`.
     */
    val stuck: BotDeliveryStuck?
        get() {
            if (!isOpen) return null
            val nonCleanup = steps.filter { it.kind != BotDeliveryStepKind.CLEANUP }
            val failed = nonCleanup.firstOrNull { it.state == BotDeliveryStepState.FAILED }
            if (failed != null) return BotDeliveryStuck(step = failed, failed = true)
            if (stoppedAt == null) return null
            val left = nonCleanup.firstOrNull {
                it.state != BotDeliveryStepState.DONE && !(held == true && it.kind == BotDeliveryStepKind.MERGE)
            }
            return left?.let { BotDeliveryStuck(step = it, failed = false) }
        }

    /** True when the work turn stopped or failed on a non-cleanup step still needing action. */
    val isUnfinished: Boolean
        get() = stuck != null

    /** True when no step delivers the change by itself and the user has not picked what happens to it. */
    val awaitsChoice: Boolean
        get() = isOpen && choice == null && steps.none { it.kind != BotDeliveryStepKind.CLEANUP }

    /**
     * Whether it waits for the user, matching desktop `botDeliveryWaits`. Its card in the thread, the
     * Bot's page and the timeline all go by this.
     */
    val waits: Boolean
        get() = awaitsChoice || isUnfinished

    /** True while the user holds it before its merge. */
    val isHeld: Boolean
        get() = isOpen && held == true

    /**
     * Whether this delivery is waiting on a user decision (`Merge` / `Push & open PR` / `Discard` / `Continue`),
     * matching desktop `isBotDeliveryPendingDecision`.
     */
    val isPendingDecision: Boolean
        get() = isHeld || waits

    /** True while an automatic delivery rule is progressing and can still be held. */
    val canHold: Boolean
        get() = isOpen &&
            rule != null &&
            held != true &&
            stoppedAt == null &&
            steps.any { it.state == BotDeliveryStepState.TODO || it.state == BotDeliveryStepState.RUNNING }
}

// ----------------------------------------------------------------------------
// 1:1 external channels and group moderation
// ----------------------------------------------------------------------------

/** Operating mode of an installed external channel plugin. */
@Serializable(with = BotChannelModeSerializer::class)
enum class BotChannelMode(val rawValue: String) {
    CONNECTIONS("connections"),
    SHARED("shared"),
    LEGACY("legacy");

    companion object {
        fun fromRaw(raw: String?): BotChannelMode =
            entries.firstOrNull { it.rawValue == raw } ?: SHARED
    }
}

private object BotChannelModeSerializer : KSerializer<BotChannelMode> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotChannelMode", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotChannelMode) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotChannelMode =
        BotChannelMode.fromRaw(decoder.decodeString())
}

/** Scope of owner pairing identity on a 1:1 channel plugin. */
@Serializable(with = BotChannelOwnerIdentitySerializer::class)
enum class BotChannelOwnerIdentity(val rawValue: String) {
    PLATFORM("platform"),
    CONNECTION("connection");

    companion object {
        fun fromRaw(raw: String?): BotChannelOwnerIdentity =
            entries.firstOrNull { it.rawValue == raw } ?: CONNECTION
    }
}

private object BotChannelOwnerIdentitySerializer : KSerializer<BotChannelOwnerIdentity> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotChannelOwnerIdentity", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotChannelOwnerIdentity) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotChannelOwnerIdentity =
        BotChannelOwnerIdentity.fromRaw(decoder.decodeString())
}

/** Target project bound to an external channel or webhook (`hostId == null` targets the Home Host). */
@Serializable(with = BotChannelProjectSerializer::class)
data class BotChannelProject(
    val hostId: String? = null,
    val path: String,
    val name: String,
) {
    fun toJsonObject(): JsonObject = buildJsonObject {
        if (hostId == null) put("hostId", JsonNull) else put("hostId", hostId)
        put("path", path)
        put("name", name)
    }
}

private object BotChannelProjectSerializer : KSerializer<BotChannelProject> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("BotChannelProject")

    override fun serialize(encoder: Encoder, value: BotChannelProject) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("BotChannelProject supports JSON encoding only")
        jsonEncoder.encodeJsonElement(value.toJsonObject())
    }

    override fun deserialize(decoder: Decoder): BotChannelProject {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("BotChannelProject supports JSON decoding only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("BotChannelProject must be a JSON object")
        return BotChannelProject(
            hostId = obj.str("hostId"),
            path = obj.str("path") ?: "",
            name = obj.str("name") ?: "",
        )
    }
}

/** Platform identity of a Bot's 1:1 external channel connection (e.g., `@dev_kettu_bot`). */
@Serializable
data class BotChannelIdentity(
    val id: String,
    val label: String,
)

/** Paired owner record on a channel connection. */
@Serializable
data class BotChannelOwner(
    val id: String,
    val label: String,
    val pairedAt: Double = 0.0,
)

/** Admission state of an external group chat that has mentioned a Bot. */
@Serializable(with = BotChannelGroupStateSerializer::class)
enum class BotChannelGroupState(val rawValue: String) {
    JOINED("joined"),
    DECLINED("declined"),
    ASKING("asking");

    companion object {
        fun fromRaw(raw: String?): BotChannelGroupState =
            entries.firstOrNull { it.rawValue == raw } ?: ASKING
    }
}

private object BotChannelGroupStateSerializer : KSerializer<BotChannelGroupState> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotChannelGroupState", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotChannelGroupState) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotChannelGroupState =
        BotChannelGroupState.fromRaw(decoder.decodeString())
}

/** Single external group chat tracked for moderation under a 1:1 channel connection. */
@Serializable
data class BotChannelGroupView(
    val chatId: String,
    val title: String,
    val state: BotChannelGroupState,
    val at: Double = 0.0,
    val lastAt: Double? = null,
    val ask: Ask? = null,
) {
    @Serializable
    data class Ask(
        val senderLabel: String,
        val text: String,
        val at: Double,
    )

    val id: String get() = chatId
}

/** Credential form specification declared by a 1:1 channel plugin manifest. */
@Serializable
data class BotChannelConnectionSpec(
    val noun: Map<String, String>? = null,
    val help: Map<String, String>? = null,
    val fields: List<PluginSetting> = emptyList(),
    val ownerIdentity: BotChannelOwnerIdentity = BotChannelOwnerIdentity.CONNECTION,
) {
    fun shownNoun(locale: String): String? {
        val map = noun?.takeIf { it.isNotEmpty() } ?: return null
        return PluginText.pick(map, "", locale).takeIf { it.isNotEmpty() }
    }

    fun shownHelp(locale: String): String? {
        val map = help?.takeIf { it.isNotEmpty() } ?: return null
        return PluginText.pick(map, "", locale).takeIf { it.isNotEmpty() }
    }

    /**
     * What each field of the form starts at: the value the connection keeps, else the plugin's own
     * default. A secret starts empty, and a kept choice the
     * plugin no longer offers falls back to the default.
     */
    fun startingValues(existing: BotChannelConnectionView?): Map<String, String> = fields.associate { field ->
        val start = if (field.isSecret) {
            null
        } else {
            existing?.fields?.get(field.key)?.takeIf(field::offers)
                ?: (field.defaultValue as? PluginSettingValue.TextVal)?.value
        }
        field.key to start.orEmpty()
    }
}

/** Live snapshot of one Bot's dedicated 1:1 connection on an external channel (never contains secrets). */
@Serializable
data class BotChannelConnectionView(
    val id: String,
    val botId: String,
    val identity: BotChannelIdentity? = null,
    val fields: Map<String, String> = emptyMap(),
    val set: List<String> = emptyList(),
    val active: Boolean = false,
    val state: BotChannelConnectionState = BotChannelConnectionState.OFF,
    val detail: String? = null,
    val conflict: Boolean = false,
    val connectedAt: Double? = null,
    val owners: List<BotChannelOwner> = emptyList(),
    val pairingCode: BotPairingCode? = null,
    val groups: List<BotChannelGroupView>? = null,
)

// ----------------------------------------------------------------------------
// Webhooks
// ----------------------------------------------------------------------------

/** Maximum length for a custom webhook static-token HTTP header name (matching Desktop). */
const val BOT_WEBHOOK_AUTH_HEADER_MAX_CHARS: Int = 64

/** Valid HTTP header name for a custom static-token header (RFC 9110 token subset, matching Desktop). */
val BOT_WEBHOOK_AUTH_HEADER_REGEX: Regex = Regex("^[A-Za-z0-9-]+$")

/** Lower-cased valid custom auth header name, or null when empty or invalid. */
fun cleanBotWebhookAuthHeader(value: String?): String? {
    val trimmed = value?.trim()?.lowercase(Locale.ROOT) ?: return null
    if (trimmed.isEmpty() || trimmed.length > BOT_WEBHOOK_AUTH_HEADER_MAX_CHARS) return null
    return if (BOT_WEBHOOK_AUTH_HEADER_REGEX.matches(trimmed)) trimmed else null
}

/** True when [raw] is either blank (use built-in headers) or a valid custom webhook auth header name. */
fun isValidBotWebhookAuthHeaderInput(raw: String): Boolean {
    val trimmed = raw.trim()
    return trimmed.isEmpty() || cleanBotWebhookAuthHeader(trimmed) != null
}

/** How a webhook entry verifies incoming HTTP calls (defaults to [SIGNATURE] on older hosts). */
@Serializable(with = BotWebhookAuthModeSerializer::class)
enum class BotWebhookAuthMode(val rawValue: String) {
    SIGNATURE("signature"),
    TOKEN("token"),
    NONE("none");

    companion object {
        fun fromRaw(raw: String?): BotWebhookAuthMode =
            entries.firstOrNull { it.rawValue == raw } ?: SIGNATURE
    }
}

private object BotWebhookAuthModeSerializer : KSerializer<BotWebhookAuthMode> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotWebhookAuthMode", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotWebhookAuthMode) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotWebhookAuthMode =
        BotWebhookAuthMode.fromRaw(decoder.decodeString())
}

/** Single Webhook entry configured on a Bot (signing secret stays in host keychain and is never sent). */
@Serializable(with = BotWebhookSerializer::class)
class BotWebhook(
    val id: String,
    val name: String = "",
    val instruction: String = "",
    maxLevel: BotGrantLevel = BotGrantLevel.READ,
    val callbackUrl: String? = null,
    val enabled: Boolean = true,
    val authMode: BotWebhookAuthMode = BotWebhookAuthMode.SIGNATURE,
    val authHeader: String? = null,
    val project: BotChannelProject? = null,
    val createdAt: Double = 0.0,
    val secretAt: Double = createdAt,
) {
    /** 该 Webhook 允许运行的最高权限级别，可由用户放开至 [BotGrantLevel.FULL]。 */
    val maxLevel: BotGrantLevel = maxLevel

    fun copy(
        id: String = this.id,
        name: String = this.name,
        instruction: String = this.instruction,
        maxLevel: BotGrantLevel = this.maxLevel,
        callbackUrl: String? = this.callbackUrl,
        enabled: Boolean = this.enabled,
        authMode: BotWebhookAuthMode = this.authMode,
        authHeader: String? = this.authHeader,
        project: BotChannelProject? = this.project,
        createdAt: Double = this.createdAt,
        secretAt: Double = this.secretAt,
    ): BotWebhook = BotWebhook(
        id = id,
        name = name,
        instruction = instruction,
        maxLevel = maxLevel,
        callbackUrl = callbackUrl,
        enabled = enabled,
        authMode = authMode,
        authHeader = authHeader,
        project = project,
        createdAt = createdAt,
        secretAt = secretAt,
    )

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is BotWebhook) return false
        return id == other.id &&
            name == other.name &&
            instruction == other.instruction &&
            maxLevel == other.maxLevel &&
            callbackUrl == other.callbackUrl &&
            enabled == other.enabled &&
            authMode == other.authMode &&
            authHeader == other.authHeader &&
            project == other.project &&
            createdAt == other.createdAt &&
            secretAt == other.secretAt
    }

    override fun hashCode(): Int {
        var result = id.hashCode()
        result = 31 * result + name.hashCode()
        result = 31 * result + instruction.hashCode()
        result = 31 * result + maxLevel.hashCode()
        result = 31 * result + (callbackUrl?.hashCode() ?: 0)
        result = 31 * result + enabled.hashCode()
        result = 31 * result + authMode.hashCode()
        result = 31 * result + (authHeader?.hashCode() ?: 0)
        result = 31 * result + (project?.hashCode() ?: 0)
        result = 31 * result + createdAt.hashCode()
        result = 31 * result + secretAt.hashCode()
        return result
    }

    override fun toString(): String =
        "BotWebhook(id=$id, name=$name, instruction=$instruction, maxLevel=$maxLevel, " +
            "callbackUrl=$callbackUrl, enabled=$enabled, authMode=$authMode, authHeader=$authHeader, " +
            "project=$project, createdAt=$createdAt, secretAt=$secretAt)"
}

private object BotWebhookSerializer : KSerializer<BotWebhook> {
    @Serializable
    private data class Surrogate(
        val id: String,
        val name: String = "",
        val instruction: String = "",
        val maxLevel: BotGrantLevel = BotGrantLevel.READ,
        val callbackUrl: String? = null,
        val enabled: Boolean = true,
        val authMode: BotWebhookAuthMode = BotWebhookAuthMode.SIGNATURE,
        val authHeader: String? = null,
        val project: BotChannelProject? = null,
        val createdAt: Double = 0.0,
        val secretAt: Double? = null,
    )

    override val descriptor: SerialDescriptor = Surrogate.serializer().descriptor

    override fun serialize(encoder: Encoder, value: BotWebhook) {
        Surrogate.serializer().serialize(
            encoder,
            Surrogate(
                id = value.id,
                name = value.name,
                instruction = value.instruction,
                maxLevel = value.maxLevel,
                callbackUrl = value.callbackUrl,
                enabled = value.enabled,
                authMode = value.authMode,
                authHeader = value.authHeader,
                project = value.project,
                createdAt = value.createdAt,
                secretAt = value.secretAt,
            ),
        )
    }

    override fun deserialize(decoder: Decoder): BotWebhook {
        val raw = Surrogate.serializer().deserialize(decoder)
        return BotWebhook(
            id = raw.id,
            name = raw.name,
            instruction = raw.instruction,
            maxLevel = raw.maxLevel,
            callbackUrl = raw.callbackUrl,
            enabled = raw.enabled,
            authMode = raw.authMode,
            authHeader = cleanBotWebhookAuthHeader(raw.authHeader),
            project = raw.project,
            createdAt = raw.createdAt,
            secretAt = raw.secretAt ?: raw.createdAt,
        )
    }
}

/** Input payload for `bots.webhookCreate` and `bots.webhookUpdate`. */
data class BotWebhookInput(
    val name: String? = null,
    val instruction: String? = null,
    val maxLevel: BotGrantLevel? = null,
    val callbackUrl: String? = null,
    /** When true, explicitly encodes `"callbackUrl": null` to clear the callback URL. */
    val clearCallbackUrl: Boolean = false,
    val enabled: Boolean? = null,
    val authMode: BotWebhookAuthMode? = null,
    val authHeader: String? = null,
    /** When true, explicitly encodes `"authHeader": null` to clear a previously configured custom header. */
    val clearAuthHeader: Boolean = false,
    val project: BotChannelProject? = null,
    /** When true, explicitly encodes `"project": null` to run in the Bot's own space. */
    val clearProject: Boolean = false,
) {
    fun toJsonObject(): JsonObject = buildJsonObject {
        if (name != null) put("name", name)
        if (instruction != null) put("instruction", instruction)
        if (maxLevel != null) {
            put("maxLevel", maxLevel.rawValue)
        }
        if (clearCallbackUrl) {
            put("callbackUrl", JsonNull)
        } else if (callbackUrl != null) {
            put("callbackUrl", callbackUrl)
        }
        if (enabled != null) put("enabled", enabled)
        if (authMode != null) put("authMode", authMode.rawValue)
        if (clearAuthHeader) {
            put("authHeader", JsonNull)
        } else if (authHeader != null) {
            put("authHeader", authHeader)
        }
        if (clearProject) {
            put("project", JsonNull)
        } else if (project != null) {
            put("project", project.toJsonObject())
        }
    }
}

/** Delivery answer status recorded for an incoming webhook invocation. */
@Serializable(with = BotWebhookAnswerStatusSerializer::class)
enum class BotWebhookAnswerStatus(val rawValue: String) {
    ACCEPTED("accepted"),
    INVALID_SIGNATURE("invalid_signature"),
    RATE_LIMITED("rate_limited"),
    REJECTED("rejected");

    companion object {
        fun fromRaw(raw: String?): BotWebhookAnswerStatus =
            entries.firstOrNull { it.rawValue == raw } ?: REJECTED
    }
}

private object BotWebhookAnswerStatusSerializer : KSerializer<BotWebhookAnswerStatus> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotWebhookAnswerStatus", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotWebhookAnswerStatus) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotWebhookAnswerStatus =
        BotWebhookAnswerStatus.fromRaw(decoder.decodeString())
}

/** Structured rejection cause code for a webhook invocation. */
@Serializable(with = BotWebhookCauseSerializer::class)
enum class BotWebhookCause(val rawValue: String) {
    NO_SECRET("no_secret"),
    OFF("off"),
    PAUSED("paused"),
    IS_PRIVATE("private"),
    GRANT_GONE("grant_gone"),
    START_FAILED("start_failed"),
    QUEUE_FULL("queue_full"),
    OTHER("other");

    companion object {
        fun fromRaw(raw: String?): BotWebhookCause =
            entries.firstOrNull { it.rawValue == raw } ?: OTHER
    }
}

private object BotWebhookCauseSerializer : KSerializer<BotWebhookCause> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotWebhookCause", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotWebhookCause) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotWebhookCause =
        BotWebhookCause.fromRaw(decoder.decodeString())
}

/** Recent incoming webhook invocation log entry. */
@Serializable
data class BotWebhookDelivery(
    val id: String,
    val webhookId: String,
    val at: Double,
    val status: BotWebhookAnswerStatus,
    val cause: BotWebhookCause? = null,
    val reason: String? = null,
    val outcome: Outcome? = null,
    val requestId: String? = null,
    val callback: CallbackState? = null,
) {
    @Serializable(with = OutcomeSerializer::class)
    enum class Outcome(val rawValue: String) {
        OPENED("opened"),
        JOINED("joined"),
        REPEAT("repeat");

        companion object {
            fun fromRaw(raw: String?): Outcome =
                entries.firstOrNull { it.rawValue == raw } ?: OPENED
        }
    }

    @Serializable(with = CallbackStateSerializer::class)
    enum class CallbackState(val rawValue: String) {
        SENT("sent"),
        FAILED("failed");

        companion object {
            fun fromRaw(raw: String?): CallbackState =
                entries.firstOrNull { it.rawValue == raw } ?: SENT
        }
    }

    private object OutcomeSerializer : KSerializer<Outcome> {
        override val descriptor: SerialDescriptor =
            PrimitiveSerialDescriptor("BotWebhookDeliveryOutcome", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: Outcome) =
            encoder.encodeString(value.rawValue)

        override fun deserialize(decoder: Decoder): Outcome =
            Outcome.fromRaw(decoder.decodeString())
    }

    private object CallbackStateSerializer : KSerializer<CallbackState> {
        override val descriptor: SerialDescriptor =
            PrimitiveSerialDescriptor("BotWebhookDeliveryCallbackState", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: CallbackState) =
            encoder.encodeString(value.rawValue)

        override fun deserialize(decoder: Decoder): CallbackState =
            CallbackState.fromRaw(decoder.decodeString())
    }
}

/** One-time signing secret returned after creating or rotating a Bot webhook. */
@Serializable
data class BotWebhookSecretResult(
    val bot: BotView,
    val webhookId: String? = null,
    val url: String,
    val secret: String,
) {
    val id: String get() = "$url#${secret.take(8)}"
}

// ----------------------------------------------------------------------------
// Bot space, workspace, external memory proposals, export, and templates
// ----------------------------------------------------------------------------

/** Single file or subdirectory entry inside a Bot's isolated workspace or space partition. */
@Serializable
data class BotWorkspaceEntry(
    val name: String,
    val path: String,
    val kind: Kind = Kind.FILE,
    val size: Long = 0L,
    val itemCount: Int? = null,
    val updatedAt: Double = 0.0,
) {
    @Serializable(with = BotWorkspaceEntryKindSerializer::class)
    enum class Kind(val rawValue: String) {
        FILE("file"),
        FOLDER("folder");

        companion object {
            fun fromRaw(raw: String?): Kind =
                entries.firstOrNull { it.rawValue == raw } ?: FILE
        }
    }

    val id: String get() = path
}

private object BotWorkspaceEntryKindSerializer : KSerializer<BotWorkspaceEntry.Kind> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotWorkspaceEntryKind", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotWorkspaceEntry.Kind) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotWorkspaceEntry.Kind =
        BotWorkspaceEntry.Kind.fromRaw(decoder.decodeString())
}

/** Directory listing snapshot returned by `bots.workspaceList`. */
@Serializable
data class BotWorkspaceList(
    val botId: String = "",
    val displayPath: String = "",
    val currentPath: String = "",
    val totalBytes: Long = 0L,
    val entries: List<BotWorkspaceEntry> = emptyList(),
) {
    companion object {
        fun empty(botId: String, displayPath: String = "", currentPath: String = ""): BotWorkspaceList =
            BotWorkspaceList(botId = botId, displayPath = displayPath, currentPath = currentPath)
    }
}

/** File preview payload returned by `bots.workspaceRead`. */
@Serializable
data class BotWorkspaceFileContent(
    val path: String,
    val content: String = "",
    val truncated: Boolean = false,
    val size: Long = 0L,
    val binary: Boolean = false,
    val workspacePath: String? = null,
    val mediaFile: MediaFile? = null,
)

/** Three-partition Bot space listing returned by `bots.spaceList`. */
@Serializable
data class BotSpaceList(
    val botId: String = "",
    val displayPath: String = "",
    val totalBytes: Long = 0L,
    val notes: List<BotWorkspaceEntry> = emptyList(),
    val inbox: List<BotWorkspaceEntry> = emptyList(),
    val temp: List<BotWorkspaceEntry> = emptyList(),
) {
    val totalFileCount: Int get() = notes.size + inbox.size + temp.size

    companion object {
        fun empty(botId: String): BotSpaceList = BotSpaceList(botId = botId)
    }
}

/** Pending Bot memory write proposal raised from an external channel or group work session. */
@Serializable
data class BotMemoryProposal(
    val sessionId: String,
    val entryId: String,
    val title: String = "",
    val description: String = "",
    val createdAt: Double = 0.0,
) {
    val id: String get() = "$sessionId:$entryId"
}

/** Archive returned by `bots.export` containing Bot config, ROLE.md, chats, memory, and space. */
data class BotExportResult(
    val fileName: String,
    val bytes: ByteArray,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is BotExportResult) return false
        return fileName == other.fileName && bytes.contentEquals(other.bytes)
    }

    override fun hashCode(): Int = 31 * fileName.hashCode() + bytes.contentHashCode()
}

/** Result returned by `bots.copyAsMySession`. */
@Serializable
data class BotCopiedSessionResult(
    val session: SessionSummary,
    val hostId: String? = null,
)

/** The order and stable IDs match the Bot gallery in the workspace. */
data class BotExampleSpec(
    val id: String,
    val defaultHandle: String,
    val avatar: BotAvatar,
    val defaultChatLevel: BotGrantLevel,
    val limits: BotLimits,
    val group: Group = Group.BUILD,
) {
    enum class Group { BUILD, QUALITY, TEAM, WRITING }

    companion object {
        private fun starter(
            id: String,
            group: Group,
            handle: String,
            preset: BotAvatarPreset,
            palette: BotAvatarPalette,
            level: BotGrantLevel,
        ) = BotExampleSpec(id, handle, BotAvatar.Preset(preset, palette), level, BotLimits.STANDARD, group)

        val ALL: List<BotExampleSpec> = listOf(
            starter("dev-manager", Group.BUILD, "dev", BotAvatarPreset.Fox, BotAvatarPalette.FOX, BotGrantLevel.COMMANDS),
            starter("pr-reviewer", Group.QUALITY, "reviewer", BotAvatarPreset.Owl, BotAvatarPalette.INDIGO, BotGrantLevel.READ),
            starter("ci-oncall", Group.QUALITY, "oncall", BotAvatarPreset.Penguin, BotAvatarPalette.AMBER, BotGrantLevel.COMMANDS),
            starter("architect", Group.BUILD, "architect", BotAvatarPreset.Elephant, BotAvatarPalette.CYAN, BotGrantLevel.READ),
            starter("code-reviewer", Group.QUALITY, "code-review", BotAvatarPreset.Bear, BotAvatarPalette.SAGE, BotGrantLevel.READ),
            starter("test-engineer", Group.BUILD, "tester", BotAvatarPreset.Rabbit, BotAvatarPalette.ROSE, BotGrantLevel.COMMANDS),
            starter("product-planner", Group.TEAM, "planner", BotAvatarPreset.Lion, BotAvatarPalette.AMBER, BotGrantLevel.READ),
            starter("design-reviewer", Group.TEAM, "ux", BotAvatarPreset.Bat, BotAvatarPalette.PLUM, BotGrantLevel.READ),
            starter("meeting-notes", Group.TEAM, "scribe", BotAvatarPreset.Snail, BotAvatarPalette.ROSE, BotGrantLevel.READ),
            starter("docs-writer", Group.WRITING, "docs", BotAvatarPreset.Turtle, BotAvatarPalette.SAGE, BotGrantLevel.WRITE),
            starter("translator", Group.WRITING, "translator", BotAvatarPreset.Lamb, BotAvatarPalette.CYAN, BotGrantLevel.READ),
            starter("release-notes", Group.WRITING, "release", BotAvatarPreset.Whale, BotAvatarPalette.INDIGO, BotGrantLevel.READ),
        )
    }
}

// ----------------------------------------------------------------------------
// Bots v2 thread entries (8 new bot_* kinds + handoff dispatch ref)
// ----------------------------------------------------------------------------

/** Sub-dispatch summary embedded in a `bot_handoff` entry. */
@Serializable
data class BotHandoffDispatchRef(
    val requestId: String,
    val title: String = "",
    val status: BotRequestStatus = BotRequestStatus.Queued,
    val sessionId: String? = null,
    val targetHostId: String? = null,
    val projectPath: String = "",
    val projectName: String = "",
)

/** Decision sent to `sessions.answerBotTargetAccess`. */
@Serializable(with = BotTargetAccessDecisionSerializer::class)
enum class BotTargetAccessDecision(val rawValue: String) {
    DECLINE("decline"),
    ALLOW_ONCE("allow_once"),
    ALLOW_PERMANENT("allow_permanent");

    companion object {
        fun fromRaw(raw: String?): BotTargetAccessDecision? =
            entries.firstOrNull { it.rawValue == raw }
    }
}

private object BotTargetAccessDecisionSerializer : KSerializer<BotTargetAccessDecision> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotTargetAccessDecision", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotTargetAccessDecision) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotTargetAccessDecision =
        BotTargetAccessDecision.fromRaw(decoder.decodeString()) ?: BotTargetAccessDecision.DECLINE
}

/** Resolved outcome of a `bot_target_access` entry. */
@Serializable(with = BotTargetAccessOutcomeSerializer::class)
sealed class BotTargetAccessOutcome {
    data class Allowed(
        val permanent: Boolean,
        val projectMode: BotHostProjectMode,
        val projectPaths: List<String>,
        val level: BotGrantLevel?,
        val promotedProject: Boolean = false,
    ) : BotTargetAccessOutcome()

    data object Declined : BotTargetAccessOutcome()
    data object Expired : BotTargetAccessOutcome()
    data object Ended : BotTargetAccessOutcome()
}

private object BotTargetAccessOutcomeSerializer : KSerializer<BotTargetAccessOutcome> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("BotTargetAccessOutcome")

    override fun serialize(encoder: Encoder, value: BotTargetAccessOutcome) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("BotTargetAccessOutcome supports JSON encoding only")
        val obj = when (value) {
            is BotTargetAccessOutcome.Allowed -> buildJsonObject {
                put("decision", if (value.permanent) "allow_permanent" else "allow_once")
                put("projectMode", value.projectMode.rawValue)
                put("projectPaths", buildJsonArray { value.projectPaths.forEach { add(JsonPrimitive(it)) } })
                value.level?.let { put("level", it.rawValue) }
                if (value.promotedProject) put("promotedProject", true)
            }
            BotTargetAccessOutcome.Declined -> buildJsonObject { put("decision", "decline") }
            BotTargetAccessOutcome.Expired -> buildJsonObject { put("decision", "expired") }
            BotTargetAccessOutcome.Ended -> buildJsonObject { put("decision", "ended") }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): BotTargetAccessOutcome {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("BotTargetAccessOutcome supports JSON decoding only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("BotTargetAccessOutcome must be a JSON object")
        return when (val decision = obj.str("decision")) {
            "allow_once", "allow_permanent" -> {
                val mode = BotHostProjectMode.fromRaw(obj.str("projectMode"))
                val paths = (obj["projectPaths"] as? JsonArray)
                    ?.mapNotNull { it.strVal() }
                    ?: emptyList()
                val level = obj.str("level")?.let { raw ->
                    BotGrantLevel.entries.firstOrNull { it.rawValue == raw }
                }
                BotTargetAccessOutcome.Allowed(
                    permanent = decision == "allow_permanent",
                    projectMode = mode,
                    projectPaths = paths,
                    level = level,
                    promotedProject = obj.bool("promotedProject") == true,
                )
            }
            "decline" -> BotTargetAccessOutcome.Declined
            "expired" -> BotTargetAccessOutcome.Expired
            "ended" -> BotTargetAccessOutcome.Ended
            else -> BotTargetAccessOutcome.Ended
        }
    }
}

/** In-session card requesting access to an unauthorized project, folder, or computer (`kind: "bot_target_access"`). */
@Serializable
data class BotTargetAccessEntry(
    val id: String,
    val botId: String = "",
    val botName: String = "",
    val botHandle: String = "",
    val hostId: String? = null,
    val hostName: String = "",
    val platform: String = "darwin",
    val online: Boolean = true,
    val alreadyAuthorizedHost: Boolean = false,
    val requestedProjectPath: String? = null,
    val requestedProjectName: String? = null,
    val requestedFolder: Boolean? = null,
    val registerProjectOnly: Boolean = false,
    val availableProjects: List<ProjectItem> = emptyList(),
    val existingProjects: List<String> = emptyList(),
    val reason: String = "",
    val level: BotGrantLevel? = null,
    val expiresAt: Double = 0.0,
    val outcome: BotTargetAccessOutcome? = null,
    val device: FromDevice? = null,
    val after: String? = null,
) {
    @Serializable
    data class ProjectItem(
        val path: String,
        val name: String,
    ) {
        val id: String get() = path
    }

    val requestedLevel: BotGrantLevel get() = level ?: BotGrantLevel.READ
}

/** Decision sent to `sessions.answerBotSshAccess`. */
@Serializable(with = BotSshAccessDecisionSerializer::class)
enum class BotSshAccessDecision(val rawValue: String) {
    DECLINE("decline"),
    ALLOW_ONCE("allow_once"),
    ALLOW_PERMANENT("allow_permanent");

    companion object {
        fun fromRaw(raw: String?): BotSshAccessDecision? =
            entries.firstOrNull { it.rawValue == raw }
    }
}

private object BotSshAccessDecisionSerializer : KSerializer<BotSshAccessDecision> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BotSshAccessDecision", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BotSshAccessDecision) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): BotSshAccessDecision =
        BotSshAccessDecision.fromRaw(decoder.decodeString()) ?: BotSshAccessDecision.DECLINE
}

/** Resolved outcome of a `bot_ssh_access` entry. */
@Serializable(with = BotSshAccessOutcomeSerializer::class)
sealed class BotSshAccessOutcome {
    data class Allowed(
        val permanent: Boolean,
        val level: BotSshGrantLevel,
    ) : BotSshAccessOutcome()

    data object Declined : BotSshAccessOutcome()
    data object Expired : BotSshAccessOutcome()
    data object Ended : BotSshAccessOutcome()
}

private object BotSshAccessOutcomeSerializer : KSerializer<BotSshAccessOutcome> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("BotSshAccessOutcome")

    override fun serialize(encoder: Encoder, value: BotSshAccessOutcome) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("BotSshAccessOutcome supports JSON encoding only")
        val obj = when (value) {
            is BotSshAccessOutcome.Allowed -> buildJsonObject {
                put("decision", if (value.permanent) "allow_permanent" else "allow_once")
                put("level", value.level.rawValue)
            }
            BotSshAccessOutcome.Declined -> buildJsonObject { put("decision", "decline") }
            BotSshAccessOutcome.Expired -> buildJsonObject { put("decision", "expired") }
            BotSshAccessOutcome.Ended -> buildJsonObject { put("decision", "ended") }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): BotSshAccessOutcome {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("BotSshAccessOutcome supports JSON decoding only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("BotSshAccessOutcome must be a JSON object")
        return when (val decision = obj.str("decision")) {
            "allow_once", "allow_permanent" -> BotSshAccessOutcome.Allowed(
                permanent = decision == "allow_permanent",
                level = BotSshGrantLevel.fromRaw(obj.str("level")),
            )
            "decline" -> BotSshAccessOutcome.Declined
            "expired" -> BotSshAccessOutcome.Expired
            "ended" -> BotSshAccessOutcome.Ended
            else -> BotSshAccessOutcome.Ended
        }
    }
}

/** In-session card requesting access to a managed SSH server (`kind: "bot_ssh_access"`). */
@Serializable
data class BotSshAccessEntry(
    val id: String,
    val botId: String = "",
    val botName: String = "",
    val serverId: String = "",
    val alias: String = "",
    val endpoint: String = "",
    val production: Boolean = false,
    val current: CurrentAccess = CurrentAccess.NONE,
    val level: BotSshGrantLevel = BotSshGrantLevel.READ,
    val reason: String = "",
    val expiresAt: Double = 0.0,
    val outcome: BotSshAccessOutcome? = null,
    val device: FromDevice? = null,
    val after: String? = null,
) {
    @Serializable(with = CurrentAccessSerializer::class)
    enum class CurrentAccess(val rawValue: String) {
        NONE("none"),
        READ("read");

        companion object {
            fun fromRaw(raw: String?): CurrentAccess =
                entries.firstOrNull { it.rawValue == raw } ?: NONE
        }
    }

    private object CurrentAccessSerializer : KSerializer<CurrentAccess> {
        override val descriptor: SerialDescriptor =
            PrimitiveSerialDescriptor("BotSshAccessCurrentAccess", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: CurrentAccess) =
            encoder.encodeString(value.rawValue)

        override fun deserialize(decoder: Decoder): CurrentAccess =
            CurrentAccess.fromRaw(decoder.decodeString())
    }
}

/** Escalated permission card surfaced from a Bot work session into its Bot chat (`kind: "bot_work_request"`). */
@Serializable
data class BotWorkRequestEntry(
    val id: String,
    val workSessionId: String = "",
    val workSessionTitle: String = "",
    val workAgentId: String = "claude-code",
    val workHostId: String? = null,
    val workHostName: String? = null,
    val toolTitle: String = "",
    val toolKind: ToolEntry.Kind = ToolEntry.Kind.OTHER,
    val locations: List<ToolEntry.Location> = emptyList(),
    val rawInput: String? = null,
    val permission: PendingPermission? = null,
    val permissionResult: PermissionResult? = null,
    val reason: String? = null,
    val after: String? = null,
) {
    val waits: Boolean get() = permission != null && permissionResult == null
}

/** External group reply review card or settled status line (`kind: "bot_channel_reply"`). */
@Serializable
data class BotChannelReplyEntry(
    val id: String,
    val botId: String = "",
    val replyId: String = "",
    val channelKey: String = "",
    val channelTitle: String = "",
    val chatTitle: String? = null,
    val sendAs: String? = null,
    val ask: Ask? = null,
    val body: String = "",
    val state: State = State.WAITING,
    val report: Boolean? = null,
    val by: SentBy? = null,
    val tookMs: Double? = null,
    val at: Double? = null,
    val edited: Boolean? = null,
    val error: String? = null,
    val after: String? = null,
) {
    @Serializable
    data class Ask(
        val senderLabel: String? = null,
        val text: String,
    )

    @Serializable(with = StateSerializer::class)
    enum class State(val rawValue: String) {
        WAITING("waiting"),
        SENT("sent"),
        KEPT("kept"),
        FAILED("failed");

        companion object {
            fun fromRaw(raw: String?): State =
                entries.firstOrNull { it.rawValue == raw } ?: WAITING
        }
    }

    @Serializable(with = SentBySerializer::class)
    enum class SentBy(val rawValue: String) {
        AUTO("auto"),
        OWNER("owner");

        companion object {
            fun fromRaw(raw: String?): SentBy =
                entries.firstOrNull { it.rawValue == raw } ?: AUTO
        }
    }

    private object StateSerializer : KSerializer<State> {
        override val descriptor: SerialDescriptor =
            PrimitiveSerialDescriptor("BotChannelReplyState", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: State) =
            encoder.encodeString(value.rawValue)

        override fun deserialize(decoder: Decoder): State =
            State.fromRaw(decoder.decodeString())
    }

    private object SentBySerializer : KSerializer<SentBy> {
        override val descriptor: SerialDescriptor =
            PrimitiveSerialDescriptor("BotChannelReplySentBy", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: SentBy) =
            encoder.encodeString(value.rawValue)

        override fun deserialize(decoder: Decoder): SentBy =
            SentBy.fromRaw(decoder.decodeString())
    }
}

/** Snapshot of a single dispatched job embedded inside `bot_receipt` and `bot_notice` entries. */
@Serializable
data class BotReceiptJob(
    val requestId: String,
    val title: String = "",
    val agentId: String = "claude-code",
    val targetHostId: String? = null,
    val targetHostName: String = "",
    val projectPath: String = "",
    val projectName: String = "",
    val workspace: Boolean? = null,
    val branch: String? = null,
    val level: BotGrantLevel? = null,
    val sessionId: String? = null,
    val status: BotRequestStatus = BotRequestStatus.Queued,
    val waitsFor: String? = null,
) {
    val id: String get() = requestId
}

/** Lightweight receipt card showing one or more background jobs dispatched by a Bot (`kind: "bot_receipt"`). */
@Serializable
data class BotReceiptEntry(
    val id: String,
    val botId: String = "",
    val jobs: List<BotReceiptJob> = emptyList(),
    val after: String? = null,
)

/** Owner-only notice in a Bot's main chat recording an external trigger (`kind: "bot_notice"`). */
@Serializable
data class BotNoticeEntry(
    val id: String,
    val botId: String = "",
    val requestId: String = "",
    val sourceKind: BotRequestSourceKind = BotRequestSourceKind.Channel,
    val sourceLabel: String = "",
    val channelKey: String? = null,
    val senderLabel: String? = null,
    val asked: String = "",
    val externalUrl: String? = null,
    val job: BotReceiptJob,
    val after: String? = null,
)

/** Pause/resume lifecycle event row inside a Bot conversation (`kind: "bot_event"`). */
@Serializable
data class BotEventEntry(
    val id: String,
    val botId: String = "",
    val botName: String = "",
    val event: EventKind = EventKind.PAUSED,
    val at: Double = 0.0,
    val after: String? = null,
) {
    @Serializable(with = EventKindSerializer::class)
    enum class EventKind(val rawValue: String) {
        PAUSED("paused"),
        RESUMED("resumed");

        companion object {
            fun fromRaw(raw: String?): EventKind =
                entries.firstOrNull { it.rawValue == raw } ?: PAUSED
        }
    }

    private object EventKindSerializer : KSerializer<EventKind> {
        override val descriptor: SerialDescriptor =
            PrimitiveSerialDescriptor("BotEventKind", PrimitiveKind.STRING)

        override fun serialize(encoder: Encoder, value: EventKind) =
            encoder.encodeString(value.rawValue)

        override fun deserialize(decoder: Decoder): EventKind =
            EventKind.fromRaw(decoder.decodeString())
    }
}

/** Code delivery status card inside a Bot conversation (`kind: "bot_delivery"`). */
@Serializable
data class BotDeliveryEntry(
    val id: String,
    val botId: String = "",
    val requestId: String = "",
    val title: String = "",
    val projectName: String = "",
    val projectPath: String = "",
    val targetHostId: String? = null,
    val branch: String? = null,
    val sessionId: String? = null,
    val delivery: BotDelivery,
    val after: String? = null,
)
