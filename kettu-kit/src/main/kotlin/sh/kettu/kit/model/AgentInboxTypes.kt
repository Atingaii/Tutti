package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import sh.kettu.kit.core.str
import java.net.URI

// ============================================================================
// Non-blocking Agent Inbox protocol (`agentInbox.*` & `agentInbox.changed`)
// 1:1 aligned with Kettu desktop `src/shared/agent-inbox.ts`
// ============================================================================

object AgentInboxConstants {
    const val FORMAT: Int = 1

    /** Default snooze duration for `agentInbox.later` when `until` is omitted (1 hour). */
    const val DEFAULT_LATER_MS: Long = 60L * 60_000L

    const val MAX_LINK_URL_CHARS: Int = 2_048
}

@Serializable(with = AgentInboxKindSerializer::class)
enum class AgentInboxKind(val rawValue: String) {
    HAND_OFF("hand_off"),
    DEFAULT_CHOSEN("default_chosen"),
    REPORT("report"),
    FAILED("failed");

    companion object {
        fun fromRaw(raw: String?): AgentInboxKind? =
            entries.firstOrNull { it.rawValue == raw }
    }
}

private object AgentInboxKindSerializer : KSerializer<AgentInboxKind> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("AgentInboxKind", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: AgentInboxKind) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): AgentInboxKind =
        AgentInboxKind.fromRaw(decoder.decodeString()) ?: AgentInboxKind.REPORT
}

@Serializable(with = AgentInboxRenderKindSerializer::class)
enum class AgentInboxRenderKind(val rawValue: String) {
    QUESTION("question"),
    PICK("pick"),
    APPROVAL("approval"),
    DECISION("decision"),
    REPORT("report");

    companion object {
        fun fromRaw(raw: String?): AgentInboxRenderKind? =
            entries.firstOrNull { it.rawValue == raw }
    }
}

private object AgentInboxRenderKindSerializer : KSerializer<AgentInboxRenderKind> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("AgentInboxRenderKind", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: AgentInboxRenderKind) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): AgentInboxRenderKind =
        AgentInboxRenderKind.fromRaw(decoder.decodeString()) ?: AgentInboxRenderKind.REPORT
}

enum class AgentInboxTone(val rawValue: String) {
    WAIT("wait"),
    DANGER("danger"),
    INFO("info"),
    OK("ok"),
}

@Serializable(with = AgentInboxStatusSerializer::class)
enum class AgentInboxStatus(val rawValue: String) {
    OPEN("open"),
    DONE("done");

    companion object {
        fun fromRaw(raw: String?): AgentInboxStatus? =
            entries.firstOrNull { it.rawValue == raw }
    }
}

private object AgentInboxStatusSerializer : KSerializer<AgentInboxStatus> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("AgentInboxStatus", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: AgentInboxStatus) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): AgentInboxStatus =
        AgentInboxStatus.fromRaw(decoder.decodeString()) ?: AgentInboxStatus.OPEN
}

enum class AgentInboxListStatus(val rawValue: String) {
    OPEN("open"),
    DONE("done"),
    ALL("all"),
}

@Serializable
data class AgentInboxOptionPreview(
    val kind: String,
    val artifactId: String? = null,
    val artifactVersion: Int? = null,
    val frame: String? = null,
    val blob: String? = null,
    val mimeType: String? = null,
    val htmlBlob: String? = null,
    val pngBlob: String? = null,
    val width: Int? = null,
    val height: Int? = null,
)

@Serializable
data class AgentInboxOption(
    val id: String,
    val title: String,
    val summary: String? = null,
    val recommended: Boolean? = null,
    val pros: List<String>? = null,
    val cons: List<String>? = null,
    val preview: AgentInboxOptionPreview? = null,
)

@Serializable
data class AgentInboxFact(
    val label: String,
    val value: String,
    val mono: Boolean? = null,
)

@Serializable
data class AgentInboxLink(
    val label: String,
    val url: String,
    val subtitle: String? = null,
)

@Serializable
data class AgentInboxArtifact(
    val id: String,
    val title: String,
    val kind: String? = null,
    val version: Int? = null,
)

/** Wire answer for `agentInbox.answer`: `"approve" | "decline" | "archive" | { option?, text? }`. */
@Serializable(with = AgentInboxAnswerSerializer::class)
sealed interface AgentInboxAnswer {
    data object Approve : AgentInboxAnswer
    data object Decline : AgentInboxAnswer
    data object Archive : AgentInboxAnswer
    data class Response(
        val option: String? = null,
        val text: String? = null,
    ) : AgentInboxAnswer

    fun toJsonElement(): kotlinx.serialization.json.JsonElement = when (this) {
        Approve -> JsonPrimitive("approve")
        Decline -> JsonPrimitive("decline")
        Archive -> JsonPrimitive("archive")
        is Response -> buildJsonObject {
            option?.trim()?.takeIf { it.isNotEmpty() }?.let { put("option", it) }
            text?.trim()?.takeIf { it.isNotEmpty() }?.let { put("text", it) }
        }
    }
}

private object AgentInboxAnswerSerializer : KSerializer<AgentInboxAnswer> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("AgentInboxAnswer")

    override fun serialize(encoder: Encoder, value: AgentInboxAnswer) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("AgentInboxAnswer requires JSON encoding")
        jsonEncoder.encodeJsonElement(value.toJsonElement())
    }

    override fun deserialize(decoder: Decoder): AgentInboxAnswer {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("AgentInboxAnswer requires JSON decoding")
        val el = jsonDecoder.decodeJsonElement()
        return when (el) {
            is JsonPrimitive -> when (el.content) {
                "approve" -> AgentInboxAnswer.Approve
                "decline" -> AgentInboxAnswer.Decline
                "archive" -> AgentInboxAnswer.Archive
                else -> AgentInboxAnswer.Response(text = el.content.takeIf { it.isNotBlank() })
            }
            is JsonObject -> AgentInboxAnswer.Response(
                option = el.str("option")?.trim()?.takeIf { it.isNotEmpty() },
                text = el.str("text")?.trim()?.takeIf { it.isNotEmpty() },
            )
            JsonNull -> AgentInboxAnswer.Archive
            else -> throw SerializationException("Invalid AgentInboxAnswer JSON element: $el")
        }
    }
}

@Serializable
data class AgentInboxDone(
    val answer: AgentInboxAnswer,
    val at: Double,
    val label: String? = null,
    val outcome: String? = null,
    val artifacts: List<AgentInboxArtifact>? = null,
) {
    val atMs: Long get() = at.toLong()
}

@Serializable
data class AgentInboxItem(
    val id: String,
    val sessionId: String,
    val taskId: String? = null,
    val projectPath: String? = null,
    val agentId: String? = null,
    val agentName: String? = null,
    val harness: String? = null,
    val botId: String? = null,
    val kind: AgentInboxKind,
    val renderKind: AgentInboxRenderKind,
    val title: String,
    val context: String? = null,
    val taskTitle: String = "",
    val createdAt: Double = 0.0,
    val updatedAt: Double = 0.0,
    val unread: Boolean = false,
    val laterAt: Double? = null,
    val status: AgentInboxStatus = AgentInboxStatus.OPEN,
    val options: List<AgentInboxOption>? = null,
    val facts: List<AgentInboxFact>? = null,
    val suggestions: List<String>? = null,
    val link: AgentInboxLink? = null,
    val artifacts: List<AgentInboxArtifact>? = null,
    val done: AgentInboxDone? = null,
    val autoGenerated: Boolean? = null,
    val turnId: String? = null,
) {
    val createdAtMs: Long get() = createdAt.toLong()
    val updatedAtMs: Long get() = updatedAt.toLong()
    val laterAtMs: Long? get() = laterAt?.toLong()
}

/** Real-time `agentInbox.changed` event payload emitted by the host. */
@Serializable
data class AgentInboxChangedPayload(
    val item: AgentInboxItem? = null,
    val removedId: String? = null,
    val allRead: Boolean? = null,
)

// ============================================================================
// Pure semantics matching `src/shared/agent-inbox.ts` & `src/shared/home-inbox.ts`
// ============================================================================

/**
 * Whether an inbox item matches bulk report archival (`agentInbox.archiveReports`).
 * Never matches `hand_off`, `default_chosen`, `failed`, or already-`done` items.
 */
fun isArchivableInboxReport(
    item: AgentInboxItem,
    autoGeneratedOnly: Boolean = false,
): Boolean {
    if (item.status != AgentInboxStatus.OPEN || item.kind != AgentInboxKind.REPORT) return false
    if (autoGeneratedOnly && item.autoGenerated != true) return false
    return true
}

/** Semantic UI tone for a non-blocking inbox item kind. */
fun agentInboxToneOf(kind: AgentInboxKind): AgentInboxTone = when (kind) {
    AgentInboxKind.HAND_OFF,
    AgentInboxKind.DEFAULT_CHOSEN,
    -> AgentInboxTone.INFO
    AgentInboxKind.REPORT -> AgentInboxTone.OK
    AgentInboxKind.FAILED -> AgentInboxTone.DANGER
}

/** Default card renderer when the caller omits `renderKind`. */
fun defaultAgentInboxRenderKind(
    kind: AgentInboxKind,
    hasOptions: Boolean = false,
): AgentInboxRenderKind = when (kind) {
    AgentInboxKind.HAND_OFF -> AgentInboxRenderKind.QUESTION
    AgentInboxKind.DEFAULT_CHOSEN -> AgentInboxRenderKind.PICK
    AgentInboxKind.REPORT -> if (hasOptions) AgentInboxRenderKind.DECISION else AgentInboxRenderKind.REPORT
    AgentInboxKind.FAILED -> if (hasOptions) AgentInboxRenderKind.DECISION else AgentInboxRenderKind.QUESTION
}

/** Checks that a link URL uses `http:` or `https:` with a valid host and bounded length. */
fun isSafeAgentInboxUrl(raw: String): Boolean {
    val trimmed = raw.trim()
    if (trimmed.isEmpty() || trimmed.length > AgentInboxConstants.MAX_LINK_URL_CHARS) return false
    if (!trimmed.startsWith("http://", ignoreCase = true) && !trimmed.startsWith("https://", ignoreCase = true)) {
        return false
    }
    if (trimmed.any { it.isWhitespace() }) return false
    return runCatching {
        val uri = URI(trimmed)
        val scheme = uri.scheme?.lowercase()
        (scheme == "http" || scheme == "https") && !uri.host.isNullOrBlank()
    }.getOrDefault(false)
}

/**
 * Whether answering [item] with [answer] wakes the session with a follow-up turn.
 * Archiving or confirming the recommended default with no text note resolves silently.
 */
fun shouldNotifySessionOnInboxAnswer(
    item: AgentInboxItem,
    answer: AgentInboxAnswer,
): Boolean {
    if (answer is AgentInboxAnswer.Archive) return false
    if (answer is AgentInboxAnswer.Response) {
        if (!answer.text.isNullOrBlank()) return true
        val optId = answer.option ?: return false
        if (item.kind == AgentInboxKind.DEFAULT_CHOSEN) {
            val recommended = item.options?.firstOrNull { it.recommended == true }
            if (recommended != null && recommended.id == optId) return false
            return true
        }
        return true
    }
    if (item.kind == AgentInboxKind.DEFAULT_CHOSEN) {
        return answer is AgentInboxAnswer.Decline
    }
    if (item.kind == AgentInboxKind.HAND_OFF) {
        return true
    }
    if (item.kind == AgentInboxKind.FAILED) {
        return answer is AgentInboxAnswer.Approve
    }
    if (item.autoGenerated == true || item.renderKind == AgentInboxRenderKind.REPORT) {
        return false
    }
    return answer is AgentInboxAnswer.Approve
}

/** Derives a human-readable done label when the caller omits an explicit label. */
fun defaultAgentInboxAnswerLabel(
    item: AgentInboxItem,
    answer: AgentInboxAnswer,
): String = when (answer) {
    AgentInboxAnswer.Archive -> "Archived"
    AgentInboxAnswer.Approve ->
        if (item.kind == AgentInboxKind.DEFAULT_CHOSEN) "Kept the default" else "Approved"
    AgentInboxAnswer.Decline -> "Declined"
    is AgentInboxAnswer.Response -> {
        val picked = answer.option?.let { optId -> item.options?.firstOrNull { it.id == optId } }
        when {
            picked != null && item.kind == AgentInboxKind.DEFAULT_CHOSEN &&
                picked.recommended == true && answer.text.isNullOrBlank() -> "Kept the default"
            picked != null -> picked.title
            !answer.option.isNullOrBlank() -> answer.option
            else -> {
                val t = answer.text?.trim().orEmpty()
                when {
                    t.length > 80 -> "${t.take(79)}…"
                    t.isNotEmpty() -> t
                    else -> "Replied"
                }
            }
        }
    }
}

enum class AgentInboxViewMode {
    REPORT,
    APPROVAL,
    QUESTION,
    PICK,
    DECISION,
}

/** Classifies how a non-blocking [AgentInboxItem] renders and responds in the Overview detail stage. */
fun agentInboxViewModeOf(item: AgentInboxItem): AgentInboxViewMode {
    if (!item.options.isNullOrEmpty()) {
        return if (item.renderKind == AgentInboxRenderKind.PICK) {
            AgentInboxViewMode.PICK
        } else {
            AgentInboxViewMode.DECISION
        }
    }
    if (item.renderKind == AgentInboxRenderKind.REPORT ||
        (item.kind == AgentInboxKind.REPORT && item.autoGenerated == true)
    ) {
        return AgentInboxViewMode.REPORT
    }
    if (item.renderKind == AgentInboxRenderKind.APPROVAL) {
        return AgentInboxViewMode.APPROVAL
    }
    if (item.renderKind == AgentInboxRenderKind.QUESTION || item.kind == AgentInboxKind.HAND_OFF) {
        return AgentInboxViewMode.QUESTION
    }
    return AgentInboxViewMode.DECISION
}

enum class AgentInboxPrimaryAction {
    ARCHIVE,
    APPROVE,
    KEEP_DEFAULT,
    SEND,
}

enum class AgentInboxPrimaryNudge {
    WRITE_ANSWER,
    PICK_OPTION,
}

data class AgentInboxPrimaryResolution(
    val action: AgentInboxPrimaryAction,
    val ready: Boolean,
    val answer: AgentInboxAnswer?,
    val nudge: AgentInboxPrimaryNudge? = null,
)

/**
 * Resolves the primary button state and submitted answer payload for a non-blocking inbox item.
 * Plain completion reports archive silently while the reply input is empty, and switch to sending
 * a wake-up follow-up as soon as the user types text.
 */
fun resolveAgentInboxPrimary(
    item: AgentInboxItem,
    selectedOptionId: String?,
    draftText: String,
): AgentInboxPrimaryResolution {
    val mode = agentInboxViewModeOf(item)
    val trimmed = draftText.trim()

    if (mode == AgentInboxViewMode.REPORT) {
        return if (trimmed.isNotEmpty()) {
            AgentInboxPrimaryResolution(
                action = AgentInboxPrimaryAction.SEND,
                ready = true,
                answer = AgentInboxAnswer.Response(text = trimmed),
            )
        } else {
            AgentInboxPrimaryResolution(
                action = AgentInboxPrimaryAction.ARCHIVE,
                ready = true,
                answer = AgentInboxAnswer.Archive,
            )
        }
    }

    if (mode == AgentInboxViewMode.APPROVAL) {
        return if (trimmed.isNotEmpty()) {
            AgentInboxPrimaryResolution(
                action = AgentInboxPrimaryAction.SEND,
                ready = true,
                answer = AgentInboxAnswer.Response(text = trimmed),
            )
        } else {
            AgentInboxPrimaryResolution(
                action = AgentInboxPrimaryAction.APPROVE,
                ready = true,
                answer = AgentInboxAnswer.Approve,
            )
        }
    }

    if (mode == AgentInboxViewMode.QUESTION) {
        return if (trimmed.isEmpty()) {
            AgentInboxPrimaryResolution(
                action = AgentInboxPrimaryAction.SEND,
                ready = false,
                answer = null,
                nudge = AgentInboxPrimaryNudge.WRITE_ANSWER,
            )
        } else {
            AgentInboxPrimaryResolution(
                action = AgentInboxPrimaryAction.SEND,
                ready = true,
                answer = AgentInboxAnswer.Response(text = trimmed),
            )
        }
    }

    val opt = selectedOptionId?.takeIf { it.isNotBlank() }
    if (opt == null && trimmed.isEmpty()) {
        return AgentInboxPrimaryResolution(
            action = AgentInboxPrimaryAction.SEND,
            ready = false,
            answer = null,
            nudge = AgentInboxPrimaryNudge.PICK_OPTION,
        )
    }

    val recommendedOpt = item.options?.firstOrNull { it.recommended == true }
    val keepingRecommendedDefault = item.kind == AgentInboxKind.DEFAULT_CHOSEN &&
        recommendedOpt != null &&
        opt == recommendedOpt.id &&
        trimmed.isEmpty()

    return AgentInboxPrimaryResolution(
        action = if (keepingRecommendedDefault) AgentInboxPrimaryAction.KEEP_DEFAULT else AgentInboxPrimaryAction.SEND,
        ready = true,
        answer = AgentInboxAnswer.Response(
            option = opt,
            text = trimmed.takeIf { it.isNotEmpty() },
        ),
    )
}

enum class AgentInboxSentFeedback {
    SENT,
    ARCHIVED,
    KEPT_DEFAULT,
    DECLINED,
}

/** Chooses the confirmation headline after answering or archiving a non-blocking inbox item. */
fun resolveAgentInboxSentFeedback(
    item: AgentInboxItem,
    answer: AgentInboxAnswer,
): AgentInboxSentFeedback {
    if (shouldNotifySessionOnInboxAnswer(item, answer)) {
        return AgentInboxSentFeedback.SENT
    }
    return when {
        answer is AgentInboxAnswer.Archive -> AgentInboxSentFeedback.ARCHIVED
        answer is AgentInboxAnswer.Decline -> AgentInboxSentFeedback.DECLINED
        item.kind == AgentInboxKind.DEFAULT_CHOSEN -> AgentInboxSentFeedback.KEPT_DEFAULT
        else -> AgentInboxSentFeedback.ARCHIVED
    }
}
