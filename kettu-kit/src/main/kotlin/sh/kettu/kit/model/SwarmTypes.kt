package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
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
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import kotlin.math.roundToInt

// ============================================================================
// Swarm Protocol Models, Graph Builder & Post Tokenizer
// (1:1 parity with desktop `src/shared/swarm.ts` & iOS `SwarmTypes.swift`)
// ============================================================================

/** Role of a member inside a swarm (`coordinator` or `worker`). */
@Serializable(with = SwarmMemberRoleSerializer::class)
enum class SwarmMemberRole(val rawValue: String) {
    COORDINATOR("coordinator"),
    WORKER("worker"),
    OTHER("other");

    companion object {
        fun fromRaw(raw: String?): SwarmMemberRole =
            entries.firstOrNull { it.rawValue == raw } ?: OTHER
    }
}

private object SwarmMemberRoleSerializer : KSerializer<SwarmMemberRole> {
    override val descriptor = PrimitiveSerialDescriptor("SwarmMemberRole", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SwarmMemberRole) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SwarmMemberRole =
        SwarmMemberRole.fromRaw(decoder.decodeString())
}

/** Lifecycle state of a swarm member (`working`, `waiting`, `stopped`, or `killed`). */
@Serializable(with = SwarmMemberStateSerializer::class)
enum class SwarmMemberState(val rawValue: String) {
    WORKING("working"),
    WAITING("waiting"),
    STOPPED("stopped"),
    KILLED("killed"),
    OTHER("other");

    companion object {
        fun fromRaw(raw: String?): SwarmMemberState =
            entries.firstOrNull { it.rawValue == raw } ?: OTHER
    }
}

private object SwarmMemberStateSerializer : KSerializer<SwarmMemberState> {
    override val descriptor = PrimitiveSerialDescriptor("SwarmMemberState", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SwarmMemberState) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SwarmMemberState =
        SwarmMemberState.fromRaw(decoder.decodeString())
}

/** Workspace isolation mode assigned to a swarm worker (`inherit`, `share`, or `branch`). */
@Serializable(with = SwarmWorkspaceModeSerializer::class)
enum class SwarmWorkspaceMode(val rawValue: String) {
    INHERIT("inherit"),
    SHARE("share"),
    BRANCH("branch"),
    OTHER("other");

    companion object {
        fun fromRaw(raw: String?): SwarmWorkspaceMode =
            entries.firstOrNull { it.rawValue == raw } ?: OTHER
    }
}

private object SwarmWorkspaceModeSerializer : KSerializer<SwarmWorkspaceMode> {
    override val descriptor = PrimitiveSerialDescriptor("SwarmWorkspaceMode", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SwarmWorkspaceMode) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SwarmWorkspaceMode =
        SwarmWorkspaceMode.fromRaw(decoder.decodeString())
}

/** Kind of post on a swarm message board. */
@Serializable(with = SwarmPostKindSerializer::class)
enum class SwarmPostKind(val rawValue: String) {
    POST("post"),
    BRIEF("brief"),
    STATUS("status"),
    FINDING("finding"),
    DECISION("decision"),
    MODEL_CHANGE("model_change"),
    SYSTEM("system"),
    OTHER("other");

    companion object {
        fun fromRaw(raw: String?): SwarmPostKind =
            entries.firstOrNull { it.rawValue == raw } ?: OTHER
    }
}

private object SwarmPostKindSerializer : KSerializer<SwarmPostKind> {
    override val descriptor = PrimitiveSerialDescriptor("SwarmPostKind", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SwarmPostKind) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SwarmPostKind =
        SwarmPostKind.fromRaw(decoder.decodeString())
}

/** Overall swarm lifecycle status (`active`, `idle`, `done`, `stopped`). */
@Serializable(with = SwarmStatusSerializer::class)
enum class SwarmStatus(val rawValue: String) {
    ACTIVE("active"),
    IDLE("idle"),
    DONE("done"),
    STOPPED("stopped"),
    OTHER("other");

    companion object {
        fun fromRaw(raw: String?): SwarmStatus =
            entries.firstOrNull { it.rawValue == raw } ?: OTHER
    }
}

private object SwarmStatusSerializer : KSerializer<SwarmStatus> {
    override val descriptor = PrimitiveSerialDescriptor("SwarmStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SwarmStatus) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SwarmStatus =
        SwarmStatus.fromRaw(decoder.decodeString())
}

/** Origin that started the swarm (`native`, `command`, `workflow`, etc.). */
@Serializable(with = SwarmSourceSerializer::class)
enum class SwarmSource(val rawValue: String) {
    NATIVE("native"),
    COMMAND("command"),
    WORKFLOW("workflow"),
    OTHER("other");

    companion object {
        fun fromRaw(raw: String?): SwarmSource =
            entries.firstOrNull { it.rawValue == raw } ?: OTHER
    }
}

private object SwarmSourceSerializer : KSerializer<SwarmSource> {
    override val descriptor = PrimitiveSerialDescriptor("SwarmSource", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SwarmSource) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SwarmSource =
        SwarmSource.fromRaw(decoder.decodeString())
}

/** One agent in the swarm roster, including its pinned model, state, workspace, and backing session. */
@Serializable(with = SwarmMemberSerializer::class)
data class SwarmMember(
    val name: String,
    val role: SwarmMemberRole = SwarmMemberRole.WORKER,
    val state: SwarmMemberState = SwarmMemberState.WAITING,
    val model: String? = null,
    val agentId: String? = null,
    val sessionId: String? = null,
    val workspace: SwarmWorkspaceMode? = null,
    val branch: String? = null,
    val brief: String? = null,
    val addedBy: String? = null,
    val task: String? = null,
    val joinedAt: Double? = null,
    val killedAt: Double? = null,
) {
    val isCoordinator: Boolean get() = role == SwarmMemberRole.COORDINATOR || name == "coordinator"
    val isAlive: Boolean get() = state != SwarmMemberState.KILLED
    val isActive: Boolean get() = state == SwarmMemberState.WORKING
    val isStandby: Boolean get() = state == SwarmMemberState.WAITING || state == SwarmMemberState.STOPPED

    /** Short model display label (e.g. `claude-sonnet-4-6` -> `Sonnet 4.6` or raw fallback). */
    val shortModel: String?
        get() = model?.takeIf { it.isNotBlank() }?.let { raw ->
            raw.substringAfterLast('/')
        }
}

private object SwarmMemberSerializer : KSerializer<SwarmMember> {
    override val descriptor = buildClassSerialDescriptor("SwarmMember")

    override fun serialize(encoder: Encoder, value: SwarmMember) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SwarmMember only supports JSON serialization")
        val obj = buildJsonObject {
            put("name", value.name)
            put("role", value.role.rawValue)
            put("state", value.state.rawValue)
            value.model?.let { put("model", it) }
            value.agentId?.let { put("agentId", it) }
            value.sessionId?.let { put("sessionId", it) }
            value.workspace?.let { put("workspace", it.rawValue) }
            value.branch?.let { put("branch", it) }
            value.brief?.let { put("brief", it) }
            value.addedBy?.let { put("addedBy", it) }
            value.task?.let { put("task", it) }
            value.joinedAt?.let { put("joinedAt", it) }
            value.killedAt?.let { put("killedAt", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SwarmMember {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SwarmMember only supports JSON deserialization")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("SwarmMember expects JSON object")
        val name = obj.str("name") ?: throw SerializationException("SwarmMember missing name")
        val roleRaw = obj.str("role")
        val stateRaw = obj.str("state")
        val wsRaw = obj.str("workspace") ?: obj.str("workspaceMode")
        return SwarmMember(
            name = name,
            role = if (roleRaw != null) SwarmMemberRole.fromRaw(roleRaw)
            else if (name == "coordinator") SwarmMemberRole.COORDINATOR else SwarmMemberRole.WORKER,
            state = if (stateRaw != null) SwarmMemberState.fromRaw(stateRaw) else SwarmMemberState.WAITING,
            model = obj.str("model"),
            agentId = obj.str("agentId"),
            sessionId = obj.str("sessionId"),
            workspace = wsRaw?.let { SwarmWorkspaceMode.fromRaw(it) },
            branch = obj.str("branch"),
            brief = obj.str("brief"),
            addedBy = obj.str("addedBy"),
            task = obj.str("task"),
            joinedAt = obj.double("joinedAt"),
            killedAt = obj.double("killedAt"),
        )
    }
}

/** One chronological post on the shared swarm message board. */
@Serializable(with = SwarmPostSerializer::class)
data class SwarmPost(
    val seq: Int,
    val from: String,
    val text: String,
    val at: Double = 0.0,
    val channel: String? = null,
    val kind: SwarmPostKind? = null,
    val mentions: List<String> = emptyList(),
    val replyTo: Int? = null,
    val fromModel: String? = null,
) {
    /** Normalized channel name (defaults to `general` when omitted). */
    val effectiveChannel: String
        get() = channel?.takeIf { it.isNotBlank() } ?: "general"

    /** Explicit mentions from the payload, falling back to `@name` tokens parsed from [text]. */
    val resolvedMentions: List<String>
        get() = if (mentions.isNotEmpty()) mentions else SwarmPostToken.extractMentions(text)
}

private object SwarmPostSerializer : KSerializer<SwarmPost> {
    override val descriptor = buildClassSerialDescriptor("SwarmPost")

    override fun serialize(encoder: Encoder, value: SwarmPost) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SwarmPost only supports JSON serialization")
        val obj = buildJsonObject {
            put("seq", value.seq)
            put("from", value.from)
            put("text", value.text)
            put("at", value.at)
            value.channel?.let { put("channel", it) }
            value.kind?.let { put("kind", it.rawValue) }
            if (value.mentions.isNotEmpty()) {
                put("mentions", JsonArray(value.mentions.map { JsonPrimitive(it) }))
            }
            value.replyTo?.let { put("replyTo", it) }
            value.fromModel?.let { put("fromModel", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SwarmPost {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SwarmPost only supports JSON deserialization")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("SwarmPost expects JSON object")
        val mentions = (obj["mentions"] as? JsonArray)
            ?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
            ?: emptyList()
        return SwarmPost(
            seq = obj.int("seq") ?: 0,
            from = obj.str("from") ?: "coordinator",
            text = obj.str("text") ?: "",
            at = obj.double("at") ?: 0.0,
            channel = obj.str("channel"),
            kind = obj.str("kind")?.let { SwarmPostKind.fromRaw(it) },
            mentions = mentions,
            replyTo = obj.int("replyTo"),
            fromModel = obj.str("fromModel"),
        )
    }
}

/** One workstream pill rendered in the Swarm header overview. */
@Serializable
data class SwarmWorkstream(
    val id: String = "",
    val title: String,
    val status: String = "pending",
    val owners: List<String> = emptyList(),
)

/** Optional goal, workstreams, and completion progress reported by the swarm coordinator. */
@Serializable(with = SwarmOverviewSerializer::class)
data class SwarmOverview(
    val goal: String? = null,
    val workstreams: List<SwarmWorkstream> = emptyList(),
    /** Normalized completion fraction in `0.0..1.0` when reported. */
    val progress: Double? = null,
) {
    /** Normalized 0..100 integer progress percent, or null if absent. */
    val progressPercent: Int?
        get() = progress?.let { (it.coerceIn(0.0, 1.0) * 100.0).roundToInt() }
}

private object SwarmOverviewSerializer : KSerializer<SwarmOverview> {
    override val descriptor = buildClassSerialDescriptor("SwarmOverview")

    override fun serialize(encoder: Encoder, value: SwarmOverview) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SwarmOverview only supports JSON serialization")
        val obj = buildJsonObject {
            value.goal?.let { put("goal", it) }
            if (value.workstreams.isNotEmpty()) {
                put("workstreams", ModelJson.encodeToJsonElement(value.workstreams))
            }
            value.progress?.let { put("progress", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SwarmOverview {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SwarmOverview only supports JSON deserialization")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("SwarmOverview expects JSON object")
        val rawStreams = obj["workstreams"] ?: obj["streams"]
        val streams = (rawStreams as? JsonArray)?.mapNotNull { el ->
            runCatching { ModelJson.decodeFromJsonElement<SwarmWorkstream>(el) }.getOrNull()
        } ?: emptyList()
        val rawProgress = (obj["progress"] as? JsonPrimitive)?.doubleOrNull
        val normalizedProgress = rawProgress?.let {
            if (it > 1.0) (it / 100.0).coerceIn(0.0, 1.0) else it.coerceIn(0.0, 1.0)
        }
        return SwarmOverview(
            goal = obj.str("goal"),
            workstreams = streams,
            progress = normalizedProgress,
        )
    }
}

/** Compact swarm summary badge used on session rows and workbench tiles. */
data class SwarmBadgeSummary(
    val active: Int,
    val total: Int,
    val title: String? = null,
) {
    val hasActive: Boolean get() = active > 0
}

/** Full live swarm snapshot carried inside `session.swarm` and patched via `session.patch`. */
@Serializable(with = SwarmSnapshotSerializer::class)
data class SwarmSnapshot(
    val id: String,
    val title: String? = null,
    val status: SwarmStatus = SwarmStatus.ACTIVE,
    val source: SwarmSource? = null,
    val coordinatorSessionId: String? = null,
    val members: List<SwarmMember> = emptyList(),
    val posts: List<SwarmPost> = emptyList(),
    val channels: List<String> = emptyList(),
    val overview: SwarmOverview? = null,
    val createdAt: Double? = null,
    val updatedAt: Double? = null,
) {
    val activeCount: Int get() = members.count { it.isActive }
    val aliveCount: Int get() = members.count { it.isAlive }
    val standbyCount: Int get() = members.count { it.isStandby }
    val removedCount: Int get() = members.count { it.state == SwarmMemberState.KILLED }
    val workerCount: Int get() = members.count { !it.isCoordinator && it.isAlive }

    /** All channels present in explicit list or referenced by posts, preserving order. */
    val effectiveChannels: List<String>
        get() {
            val out = LinkedHashSet<String>()
            channels.filter { it.isNotBlank() }.forEach { out.add(it) }
            posts.forEach { out.add(it.effectiveChannel) }
            return out.toList()
        }

    val latestPost: SwarmPost? get() = posts.maxByOrNull { it.seq }

    val badgeSummary: SwarmBadgeSummary
        get() = SwarmBadgeSummary(
            active = activeCount,
            total = aliveCount.coerceAtLeast(members.size),
            title = title,
        )

    fun member(name: String): SwarmMember? =
        members.firstOrNull { it.name.equals(name, ignoreCase = true) }

    companion object {
        /**
         * Extracts a swarm snapshot update from a `session.patch` / `session.update` raw event
         * matching [sessionId], or returns null when the event does not update `swarm`.
         */
        fun fromEvent(eventJson: JsonElement?, sessionId: String): SwarmSnapshot? {
            val obj = eventJson as? JsonObject ?: return null
            val type = obj.str("type")
            if (type != "session.patch" && type != "session.update" && type != "swarm.update") return null
            val evSessionId = obj.str("sessionId")
            if (evSessionId != null && evSessionId != sessionId) return null
            val patch = obj["patch"] as? JsonObject
            val swarmEl = obj["swarm"] ?: patch?.get("swarm") ?: return null
            if (swarmEl is JsonNull) return null
            return runCatching { ModelJson.decodeFromJsonElement<SwarmSnapshot>(swarmEl) }.getOrNull()
        }
    }
}

private object SwarmSnapshotSerializer : KSerializer<SwarmSnapshot> {
    override val descriptor = buildClassSerialDescriptor("SwarmSnapshot")

    override fun serialize(encoder: Encoder, value: SwarmSnapshot) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("SwarmSnapshot only supports JSON serialization")
        val obj = buildJsonObject {
            put("id", value.id)
            value.title?.let { put("title", it) }
            put("status", value.status.rawValue)
            value.source?.let { put("source", it.rawValue) }
            value.coordinatorSessionId?.let { put("coordinatorSessionId", it) }
            put("members", ModelJson.encodeToJsonElement(value.members))
            put("posts", ModelJson.encodeToJsonElement(value.posts))
            if (value.channels.isNotEmpty()) {
                put("channels", JsonArray(value.channels.map { JsonPrimitive(it) }))
            }
            value.overview?.let { put("overview", ModelJson.encodeToJsonElement(it)) }
            value.createdAt?.let { put("createdAt", it) }
            value.updatedAt?.let { put("updatedAt", it) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SwarmSnapshot {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("SwarmSnapshot only supports JSON deserialization")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("SwarmSnapshot expects JSON object")
        val id = obj.str("id") ?: obj.str("swarmId") ?: ""
        val members = (obj["members"] as? JsonArray)?.mapNotNull { el ->
            runCatching { ModelJson.decodeFromJsonElement<SwarmMember>(el) }.getOrNull()
        } ?: emptyList()
        val posts = (obj["posts"] as? JsonArray)?.mapNotNull { el ->
            runCatching { ModelJson.decodeFromJsonElement<SwarmPost>(el) }.getOrNull()
        } ?: emptyList()
        val channels = (obj["channels"] as? JsonArray)?.mapNotNull { el ->
            (el as? JsonPrimitive)?.contentOrNull
        } ?: emptyList()
        val overview = obj["overview"]?.takeIf { it !is JsonNull }?.let { el ->
            runCatching { ModelJson.decodeFromJsonElement<SwarmOverview>(el) }.getOrNull()
        }
        return SwarmSnapshot(
            id = id,
            title = obj.str("title"),
            status = SwarmStatus.fromRaw(obj.str("status") ?: "active"),
            source = obj.str("source")?.let { SwarmSource.fromRaw(it) },
            coordinatorSessionId = obj.str("coordinatorSessionId"),
            members = members,
            posts = posts,
            channels = channels,
            overview = overview,
            createdAt = obj.double("createdAt"),
            updatedAt = obj.double("updatedAt"),
        )
    }
}

/** Membership metadata attached to a worker session's `subagent.swarmMember`. */
@Serializable
data class SwarmMemberInfo(
    val swarmId: String = "",
    val coordinatorSessionId: String? = null,
    val name: String,
    val role: SwarmMemberRole = SwarmMemberRole.WORKER,
    val model: String? = null,
    val workspace: SwarmWorkspaceMode? = null,
)

/** Resolved swarm state for a session (either hosting a swarm directly or participating as a worker). */
data class SessionSwarmState(
    val swarm: SwarmSnapshot? = null,
    val memberInfo: SwarmMemberInfo? = null,
    val resolvedCoordinatorSessionId: String? = null,
) {
    val hasSwarm: Boolean get() = swarm != null
}

/** Directed communication edge between two members on the Swarm Graph tab. */
data class SwarmGraphEdge(
    val from: String,
    val to: String,
    val count: Int,
    val lastSeq: Int,
) {
    val id: String get() = "$from->$to"

    companion object {
        /**
         * Aggregates directed `@mention` edges across [posts] (optionally sliced up to [upToSeq]).
         * `@all` fans out to every other member in [members].
         */
        fun build(
            members: List<SwarmMember>,
            posts: List<SwarmPost>,
            upToSeq: Int? = null,
        ): List<SwarmGraphEdge> {
            val memberNames = members.map { it.name }.toSet()
            val counts = LinkedHashMap<Pair<String, String>, Pair<Int, Int>>()
            val filtered = if (upToSeq != null) posts.filter { it.seq <= upToSeq } else posts
            for (post in filtered) {
                val targets = LinkedHashSet<String>()
                for (mention in post.resolvedMentions) {
                    if (mention.equals("all", ignoreCase = true)) {
                        memberNames.filterTo(targets) { !it.equals(post.from, ignoreCase = true) }
                    } else {
                        val matched = memberNames.firstOrNull { it.equals(mention, ignoreCase = true) }
                        if (matched != null && !matched.equals(post.from, ignoreCase = true)) {
                            targets.add(matched)
                        }
                    }
                }
                for (target in targets) {
                    val key = post.from to target
                    val prev = counts[key]
                    counts[key] = ((prev?.first ?: 0) + 1) to maxOf(prev?.second ?: 0, post.seq)
                }
            }
            return counts.entries.map { (pair, stats) ->
                SwarmGraphEdge(
                    from = pair.first,
                    to = pair.second,
                    count = stats.first,
                    lastSeq = stats.second,
                )
            }
        }
    }
}

/** Structured inline tokens parsed from a swarm board post body. */
sealed class SwarmPostToken {
    data class Plain(val text: String) : SwarmPostToken()
    data class Mention(val name: String) : SwarmPostToken()
    data class SeqRef(val seq: Int) : SwarmPostToken()
    data class Code(val text: String) : SwarmPostToken()

    companion object {
        private val TOKEN_REGEX = Regex("`([^`]+)`|(?<![A-Za-z0-9._-])@([a-zA-Z0-9][a-zA-Z0-9_-]{0,23})|(?<![A-Za-z0-9_])#([1-9][0-9]{0,5})\\b")

        /** Tokenizes a post body into plain spans, inline code, `@mentions`, and `#seq` references. */
        fun tokenize(text: String): List<SwarmPostToken> {
            if (text.isEmpty()) return emptyList()
            val tokens = mutableListOf<SwarmPostToken>()
            var cursor = 0
            for (match in TOKEN_REGEX.findAll(text)) {
                val start = match.range.first
                if (start > cursor) {
                    tokens.add(Plain(text.substring(cursor, start)))
                }
                val code = match.groups[1]?.value
                val mention = match.groups[2]?.value
                val seqStr = match.groups[3]?.value
                when {
                    code != null -> tokens.add(Code(code))
                    mention != null -> tokens.add(Mention(mention))
                    seqStr != null -> seqStr.toIntOrNull()?.let { tokens.add(SeqRef(it)) }
                }
                cursor = match.range.last + 1
            }
            if (cursor < text.length) {
                tokens.add(Plain(text.substring(cursor)))
            }
            return tokens
        }

        /** Extracts unique `@mention` names outside backtick code spans, ignoring email addresses. */
        fun extractMentions(text: String): List<String> =
            tokenize(text).filterIsInstance<Mention>().map { it.name }.distinct()
    }
}

/** Coordinator composer prompt helpers for member management actions (matching iOS `SwarmCoordinatorPrompts`). */
object SwarmCoordinatorPrompts {
    fun switchModelPrompt(memberName: String): String =
        "Please switch @$memberName to a different model and confirm once updated."

    fun removeMemberPrompt(memberName: String): String =
        "Please wrap up and remove @$memberName from the swarm once their work is landed."

    fun directMessageBanner(memberName: String): String =
        "Direct message · @$memberName"
}
