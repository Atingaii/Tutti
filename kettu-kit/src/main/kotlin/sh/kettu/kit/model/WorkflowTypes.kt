package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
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
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObjNullable
import sh.kettu.kit.core.str
import java.util.Locale

// ============================================================================
// Workflow 流程图、任务、轮次、建议卡片与交付物（1:1 对照 WorkflowTypes.swift / WorkflowSuggestion.swift）
// ============================================================================

/** 任务执行节奏档位。 */
@Serializable(with = PaceSerializer::class)
enum class Pace(val rawValue: String) {
    QUICK("quick"),
    BALANCED("balanced"),
    THOROUGH("thorough");

    companion object {
        fun fromRaw(raw: String?): Pace = entries.firstOrNull { it.rawValue == raw } ?: BALANCED
    }
}

private object PaceSerializer : KSerializer<Pace> {
    override val descriptor = PrimitiveSerialDescriptor("Pace", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Pace) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): Pace = Pace.fromRaw(decoder.decodeString())
}

/** 步骤执行者类型。 */
@Serializable(with = StepBySerializer::class)
enum class StepBy(val rawValue: String) {
    AGENT("agent"),
    YOU("you"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): StepBy = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object StepBySerializer : KSerializer<StepBy> {
    override val descriptor = PrimitiveSerialDescriptor("StepBy", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: StepBy) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): StepBy = StepBy.fromRaw(decoder.decodeString())
}

/** 步骤需提交的产出类型。 */
@Serializable(with = HandInSerializer::class)
enum class HandIn(val rawValue: String) {
    DOCUMENT("document"),
    OUTCOME("outcome"),
    NOTE("note"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): HandIn = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object HandInSerializer : KSerializer<HandIn> {
    override val descriptor = PrimitiveSerialDescriptor("HandIn", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: HandIn) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): HandIn = HandIn.fromRaw(decoder.decodeString())
}

/** 任务结束结局。 */
@Serializable(with = TaskEndSerializer::class)
enum class TaskEnd(val rawValue: String) {
    DONE("done"),
    DROPPED("dropped"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): TaskEnd = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object TaskEndSerializer : KSerializer<TaskEnd> {
    override val descriptor = PrimitiveSerialDescriptor("TaskEnd", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: TaskEnd) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): TaskEnd = TaskEnd.fromRaw(decoder.decodeString())
}

/** 步骤的一条流向边。 */
@Serializable
data class WorkflowOutcome(
    val name: String,
    val to: List<String> = emptyList(),
    val end: TaskEnd? = null,
    val limit: Int? = null,
)

/** 步骤会话附带的 MCP 与 Skill 工具列表。 */
@Serializable
data class StepTools(
    val mcp: List<String> = emptyList(),
    val skills: List<String> = emptyList(),
)

/** Workflow 中的单个步骤定义。 */
@Serializable
data class WorkflowStep(
    val id: String,
    val name: String,
    val prompt: String = "",
    val by: StepBy = StepBy.AGENT,
    val handIn: HandIn = HandIn.OUTCOME,
    val outcomes: List<WorkflowOutcome> = emptyList(),
    val youReview: Boolean = false,
    val hint: String? = null,
    val reviewOf: List<String> = emptyList(),
    val tools: StepTools = StepTools(),
)

/** Workflow 多语言翻译表。 */
@Serializable
data class WorkflowLocale(
    val name: String? = null,
    val description: String? = null,
    val steps: Map<String, String>? = null,
)

/** 完整的 Workflow 流程图定义。 */
@Serializable
data class Workflow(
    val format: Int = 1,
    val name: String,
    val description: String = "",
    val locales: Map<String, WorkflowLocale> = emptyMap(),
    val sendBackLimit: Int = 3,
    val steps: List<WorkflowStep> = emptyList(),
) {
    fun stepIndex(stepId: String): Int? = steps.indexOfFirst { it.id == stepId }.takeIf { it >= 0 }

    /** 判断某条 outcome 边是否为指向自身或上游步骤的“退回边”。 */
    fun isBack(fromStepId: String, outcome: WorkflowOutcome): Boolean {
        val at = stepIndex(fromStepId) ?: return false
        return outcome.to.any { (stepIndex(it) ?: Int.MAX_VALUE) <= at }
    }

    fun stepName(stepId: String, locale: String? = null): String {
        if (locale != null) {
            locales[locale]?.steps?.get(stepId)?.let { return it }
        }
        return steps.firstOrNull { it.id == stepId }?.name ?: stepId
    }

    fun text(locale: String? = null): Pair<String, String> {
        val own = locale?.let { locales[it] }
        return (own?.name ?: name) to (own?.description ?: description)
    }

    /** 构建面向 Android Canvas/Compose 渲染的流程图节点与有向边模型。 */
    fun toFlowchart(task: TaskView? = null, locale: String? = null): WorkflowFlowchart {
        val stepSummaries = task?.summary?.steps?.associateBy { it.id }.orEmpty()
        val nodes = steps.mapIndexed { idx, step ->
            val summary = stepSummaries[step.id]
            FlowchartNode(
                id = step.id,
                name = stepName(step.id, locale),
                index = idx,
                by = step.by,
                handIn = step.handIn,
                youReview = step.youReview,
                state = summary?.state ?: StepState.NOT_REACHED,
                rounds = summary?.rounds ?: 0,
                agentId = summary?.agentId,
                sessionId = summary?.sessionId,
            )
        }
        val takenByKey = task?.arrows?.associateBy { "${it.from}\u0000${it.outcome}" }.orEmpty()
        val edges = ArrayList<FlowchartEdge>()
        for (step in steps) {
            for (outcome in step.outcomes) {
                val back = isBack(step.id, outcome)
                val arrow = takenByKey["${step.id}\u0000${outcome.name}"]
                if (outcome.to.isEmpty()) {
                    edges.add(
                        FlowchartEdge(
                            from = step.id,
                            to = null,
                            outcome = outcome.name,
                            end = outcome.end,
                            back = false,
                            taken = arrow?.taken ?: 0,
                            limit = outcome.limit,
                        ),
                    )
                } else {
                    for (target in outcome.to) {
                        edges.add(
                            FlowchartEdge(
                                from = step.id,
                                to = target,
                                outcome = outcome.name,
                                end = null,
                                back = back,
                                taken = arrow?.taken ?: 0,
                                limit = outcome.limit ?: if (back) sendBackLimit else null,
                            ),
                        )
                    }
                }
            }
        }
        return WorkflowFlowchart(nodes = nodes, edges = edges)
    }
}

/** 流程图渲染节点。 */
data class FlowchartNode(
    val id: String,
    val name: String,
    val index: Int,
    val by: StepBy,
    val handIn: HandIn,
    val youReview: Boolean,
    val state: StepState = StepState.NOT_REACHED,
    val rounds: Int = 0,
    val agentId: String? = null,
    val sessionId: String? = null,
)

/** 流程图渲染有向边（`to == null` 表示流向任务终止节点）。 */
data class FlowchartEdge(
    val from: String,
    val to: String?,
    val outcome: String,
    val end: TaskEnd? = null,
    val back: Boolean = false,
    val taken: Int = 0,
    val limit: Int? = null,
)

/** 完整的 Workflow 可视化流程图结构。 */
data class WorkflowFlowchart(
    val nodes: List<FlowchartNode>,
    val edges: List<FlowchartEdge>,
)

/** Workflow 校验错误项。 */
@Serializable
data class WorkflowProblem(
    val at: String,
    val message: String,
)

/** Workflow 来源分类。 */
@Serializable(with = WorkflowSourceSerializer::class)
enum class WorkflowSource(val rawValue: String) {
    OFFICIAL("official"),
    GITHUB("github"),
    FILE("file"),
    AGENT("agent"),
    USER("user"),
    COMMUNITY("community"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): WorkflowSource = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object WorkflowSourceSerializer : KSerializer<WorkflowSource> {
    override val descriptor = PrimitiveSerialDescriptor("WorkflowSource", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: WorkflowSource) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): WorkflowSource = WorkflowSource.fromRaw(decoder.decodeString())
}

/** Workflow 来源溯源详情。 */
@Serializable(with = WorkflowOriginSerializer::class)
sealed class WorkflowOrigin {
    data class GitHub(val url: String) : WorkflowOrigin()
    data class File(val name: String) : WorkflowOrigin()
    data class Agent(val sessionId: String, val agentId: String) : WorkflowOrigin()
    data class Community(val listingId: String, val version: String, val handle: String, val slug: String) : WorkflowOrigin()
    data object Unknown : WorkflowOrigin()
}

private object WorkflowOriginSerializer : KSerializer<WorkflowOrigin> {
    override val descriptor = buildClassSerialDescriptor("WorkflowOrigin")

    override fun serialize(encoder: Encoder, value: WorkflowOrigin) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("WorkflowOrigin 仅支持 JSON")
        val obj = when (value) {
            is WorkflowOrigin.GitHub -> buildJsonObject { put("kind", "github"); put("url", value.url) }
            is WorkflowOrigin.File -> buildJsonObject { put("kind", "file"); put("name", value.name) }
            is WorkflowOrigin.Agent -> buildJsonObject {
                put("kind", "agent"); put("sessionId", value.sessionId); put("agentId", value.agentId)
            }
            is WorkflowOrigin.Community -> buildJsonObject {
                put("kind", "community")
                put("listingId", value.listingId)
                put("version", value.version)
                put("handle", value.handle)
                put("slug", value.slug)
            }
            WorkflowOrigin.Unknown -> buildJsonObject { put("kind", "unknown") }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): WorkflowOrigin {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("WorkflowOrigin 仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return WorkflowOrigin.Unknown
        return when (obj.str("kind")) {
            "github" -> WorkflowOrigin.GitHub(obj.str("url") ?: "")
            "file" -> WorkflowOrigin.File(obj.str("name") ?: "")
            "agent" -> WorkflowOrigin.Agent(obj.str("sessionId") ?: "", obj.str("agentId") ?: "")
            "community" -> WorkflowOrigin.Community(
                listingId = obj.str("listingId") ?: "",
                version = obj.str("version") ?: "",
                handle = obj.str("handle") ?: "",
                slug = obj.str("slug") ?: "",
            )
            else -> WorkflowOrigin.Unknown
        }
    }
}

/** Workflow 审批状态。 */
@Serializable(with = WorkflowApprovalSerializer::class)
enum class WorkflowApproval(val rawValue: String) {
    OFFICIAL("official"),
    APPROVED("approved"),
    PENDING("pending"),
    CHANGED("changed"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): WorkflowApproval = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object WorkflowApprovalSerializer : KSerializer<WorkflowApproval> {
    override val descriptor = PrimitiveSerialDescriptor("WorkflowApproval", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: WorkflowApproval) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): WorkflowApproval = WorkflowApproval.fromRaw(decoder.decodeString())
}

/** 某个步骤指定的执行 Agent、模型与推理档位。 */
@Serializable
data class StepPick(
    val agentId: String,
    val model: String? = null,
    val effort: String? = null,
) {
    /** 主机要求显式输出 null（不能省略 model/effort 键）。 */
    fun toWireJson(): JsonObject = jsonObjNullable(
        "agentId" to agentId,
        "model" to model,
        "effort" to effort,
    )
}

/** Workflow 库条目。 */
@Serializable
data class WorkflowEntry(
    val id: String,
    val source: WorkflowSource = WorkflowSource.UNKNOWN,
    val workflow: Workflow? = null,
    val name: String,
    val problems: List<WorkflowProblem> = emptyList(),
    val approval: WorkflowApproval = WorkflowApproval.UNKNOWN,
    val hash: String = "",
    val origin: WorkflowOrigin? = null,
    val file: String? = null,
    val addedAt: Double? = null,
    /** When the current or last approved version was approved; null before approval or on an older host. */
    val approvedAt: Double? = null,
    /** When an approved workflow's file changed; null while unchanged, unapproved, or on an older host. */
    val changedAt: Double? = null,
    val pins: Map<String, StepPick> = emptyMap(),
    /** 工作流是否启用；旧版主机省略时默认为 true。 */
    val enabled: Boolean = true,
    /** 若由插件附带安装，记录来源插件 ID 或名称。 */
    val plugin: String? = null,
) {
    val usable: Boolean
        get() = workflow != null && problems.isEmpty() &&
            (approval == WorkflowApproval.OFFICIAL || approval == WorkflowApproval.APPROVED)
}

/**
 * Snapshot of what a changed workflow looked like when the user last approved it, returned by
 * `workflows.read` so clients can display a unified diff alongside approval and change timestamps.
 */
@Serializable
data class ApprovedWorkflow(
    /** SHA-256 of the approved file as read, hex. */
    val hash: String,
    /** Approved YAML file text; null when the approval predates keeping a copy. */
    val text: String? = null,
    /** Parsed approved workflow; null when [text] is absent or no longer parses. */
    val workflow: Workflow? = null,
    /** When this version was approved; null when the record predates keeping the timestamp. */
    val approvedAt: Double? = null,
    /** When the file changed after approval; null while unchanged. */
    val changedAt: Double? = null,
)

@Serializable
data class WorkflowFile(
    val entry: WorkflowEntry,
    val text: String? = null,
    /** Snapshot of the previously approved version when the workflow changed; null otherwise or on older hosts. */
    val approved: ApprovedWorkflow? = null,
)

@Serializable
data class WorkflowRefresh(
    val entry: WorkflowEntry,
    val changed: Boolean,
)

@Serializable
data class WorkflowSettings(
    val suggest: Boolean = true,
    val agents: List<Agent> = emptyList(),
) {
    @Serializable
    data class Agent(
        val agentId: String,
        val allowed: Boolean,
        val byDefault: Boolean,
    )
}

// ============================================================================
// 任务状态、轮次（TaskRound）、阻塞原因与交付物
// ============================================================================

@Serializable(with = TaskStatusSerializer::class)
enum class TaskStatus(val rawValue: String) {
    RUNNING("running"),
    DONE("done"),
    DROPPED("dropped"),
    CANCELLED("cancelled"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): TaskStatus = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object TaskStatusSerializer : KSerializer<TaskStatus> {
    override val descriptor = PrimitiveSerialDescriptor("TaskStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: TaskStatus) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): TaskStatus = TaskStatus.fromRaw(decoder.decodeString())
}

@Serializable(with = StepStateSerializer::class)
enum class StepState(val rawValue: String) {
    NOT_REACHED("not_reached"),
    WAITING("waiting"),
    RUNNING("running"),
    NEEDS_YOU("needs_you"),
    ERROR("error"),
    DONE("done"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): StepState = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object StepStateSerializer : KSerializer<StepState> {
    override val descriptor = PrimitiveSerialDescriptor("StepState", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: StepState) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): StepState = StepState.fromRaw(decoder.decodeString())
}

@Serializable(with = PickedBySerializer::class)
sealed class PickedBy {
    data object First : PickedBy()
    data object TaskPin : PickedBy()
    data object WorkflowPin : PickedBy()
    data class Agent(val stepId: String, val roundId: String, val agentId: String) : PickedBy()
    data class Previous(val roundId: String) : PickedBy()
    data object Person : PickedBy()
    data object Unknown : PickedBy()
}

private object PickedBySerializer : KSerializer<PickedBy> {
    override val descriptor = buildClassSerialDescriptor("PickedBy")
    override fun serialize(encoder: Encoder, value: PickedBy) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("PickedBy 仅支持 JSON")
        val obj = when (value) {
            PickedBy.First -> buildJsonObject { put("kind", "first") }
            PickedBy.TaskPin -> buildJsonObject { put("kind", "task_pin") }
            PickedBy.WorkflowPin -> buildJsonObject { put("kind", "workflow_pin") }
            is PickedBy.Agent -> buildJsonObject {
                put("kind", "agent"); put("stepId", value.stepId); put("roundId", value.roundId); put("agentId", value.agentId)
            }
            is PickedBy.Previous -> buildJsonObject { put("kind", "previous"); put("roundId", value.roundId) }
            PickedBy.Person -> buildJsonObject { put("kind", "person") }
            PickedBy.Unknown -> buildJsonObject { put("kind", "unknown") }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): PickedBy {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("PickedBy 仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return PickedBy.Unknown
        return when (obj.str("kind")) {
            "first" -> PickedBy.First
            "task_pin" -> PickedBy.TaskPin
            "workflow_pin" -> PickedBy.WorkflowPin
            "agent" -> PickedBy.Agent(obj.str("stepId") ?: "", obj.str("roundId") ?: "", obj.str("agentId") ?: "")
            "previous" -> PickedBy.Previous(obj.str("roundId") ?: "")
            "person" -> PickedBy.Person
            else -> PickedBy.Unknown
        }
    }
}

@Serializable(with = RoundStateSerializer::class)
enum class RoundState(val rawValue: String) {
    QUEUED("queued"),
    STARTING("starting"),
    WORKING("working"),
    PICKING("picking"),
    REVIEWING("reviewing"),
    PERSON("person"),
    STUCK("stuck"),
    DONE("done"),
    STOPPED("stopped"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): RoundState = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object RoundStateSerializer : KSerializer<RoundState> {
    override val descriptor = PrimitiveSerialDescriptor("RoundState", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: RoundState) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): RoundState = RoundState.fromRaw(decoder.decodeString())
}

@Serializable(with = StuckReasonSerializer::class)
enum class StuckReason(val rawValue: String) {
    SEND_BACK_LIMIT("send_back_limit"),
    NO_REPORT("no_report"),
    NO_PICK("no_pick"),
    PICKS_REFUSED("picks_refused"),
    SESSION_GONE("session_gone"),
    START_FAILED("start_failed"),
    MERGE_FAILED("merge_failed"),
    PATHS_OUTSIDE("paths_outside"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): StuckReason = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object StuckReasonSerializer : KSerializer<StuckReason> {
    override val descriptor = PrimitiveSerialDescriptor("StuckReason", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: StuckReason) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): StuckReason = StuckReason.fromRaw(decoder.decodeString())
}

@Serializable
data class SentBack(
    val stepId: String,
    val roundId: String,
    val outcome: String? = null,
    val note: String? = null,
    val comments: List<String> = emptyList(),
    val by: String,
    val count: Int,
    val limit: Int,
)

@Serializable
data class HandedDocument(
    val artifactId: String,
    val version: Int,
    val title: String,
)

/** 任务某一步的一次执行轮次。 */
@Serializable
data class RoundView(
    val id: String,
    val stepId: String,
    val n: Int,
    val state: RoundState = RoundState.UNKNOWN,
    val by: StepPick? = null,
    val pickedBy: PickedBy = PickedBy.Unknown,
    val reason: String? = null,
    val sessionId: String? = null,
    val hostId: String? = null,
    val hostName: String? = null,
    val projectPath: String? = null,
    val branch: String? = null,
    val queuedAt: Double = 0.0,
    val startedAt: Double? = null,
    val endedAt: Double? = null,
    val outcome: String? = null,
    val note: String? = null,
    val document: HandedDocument? = null,
    val sentBack: SentBack? = null,
    val stuck: Stuck? = null,
    val asking: Boolean = false,
    val awaitingUser: Boolean = false,
    val question: String? = null,
    val pausedByCircuitBreaker: Boolean = false,
    val merge: Merge? = null,
) {
    @Serializable
    data class Stuck(
        val reason: StuckReason,
        val detail: String? = null,
    )

    @Serializable
    data class Merge(
        val branches: List<String> = emptyList(),
        val conflicts: List<String> = emptyList(),
        val error: String? = null,
    )
}

/** `RoundView` 的领域别名。 */
typealias TaskRound = RoundView

@Serializable(with = BlockedReasonSerializer::class)
sealed class BlockedReason {
    data class Limit(val agentId: String, val resetsAt: Double? = null) : BlockedReason()
    data class Unusable(val agentId: String, val why: String) : BlockedReason()
    data object NoAgent : BlockedReason()
    data object NoPicker : BlockedReason()
    data class Picking(val roundId: String) : BlockedReason()
    data object Unknown : BlockedReason()
}

private object BlockedReasonSerializer : KSerializer<BlockedReason> {
    override val descriptor = buildClassSerialDescriptor("BlockedReason")
    override fun serialize(encoder: Encoder, value: BlockedReason) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("BlockedReason 仅支持 JSON")
        val obj = when (value) {
            is BlockedReason.Limit -> buildJsonObject {
                put("kind", "limit"); put("agentId", value.agentId); value.resetsAt?.let { put("resetsAt", it) }
            }
            is BlockedReason.Unusable -> buildJsonObject {
                put("kind", "unusable"); put("agentId", value.agentId); put("why", value.why)
            }
            BlockedReason.NoAgent -> buildJsonObject { put("kind", "no_agent") }
            BlockedReason.NoPicker -> buildJsonObject { put("kind", "no_picker") }
            is BlockedReason.Picking -> buildJsonObject { put("kind", "picking"); put("roundId", value.roundId) }
            BlockedReason.Unknown -> buildJsonObject { put("kind", "unknown") }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): BlockedReason {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("BlockedReason 仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return BlockedReason.Unknown
        return when (obj.str("kind")) {
            "limit" -> BlockedReason.Limit(obj.str("agentId") ?: "", obj.double("resetsAt"))
            "unusable" -> BlockedReason.Unusable(obj.str("agentId") ?: "", obj.str("why") ?: "")
            "no_agent" -> BlockedReason.NoAgent
            "no_picker" -> BlockedReason.NoPicker
            "picking" -> BlockedReason.Picking(obj.str("roundId") ?: "")
            else -> BlockedReason.Unknown
        }
    }
}

@Serializable
data class HeldPick(
    val by: StepPick,
    val pickedBy: PickedBy,
    val reason: String? = null,
)

@Serializable
data class WaitingView(
    val stepId: String,
    val since: Double,
    val blocked: BlockedReason? = null,
    val pick: HeldPick? = null,
)

@Serializable(with = CircuitBreakerKindSerializer::class)
enum class CircuitBreakerKind(val rawValue: String) {
    MAX_ROUNDS("max_rounds"),
    MAX_DURATION("max_duration"),
    UNKNOWN("unknown");

    companion object {
        fun fromRaw(raw: String?): CircuitBreakerKind =
            entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
    }
}

private object CircuitBreakerKindSerializer : KSerializer<CircuitBreakerKind> {
    override val descriptor = PrimitiveSerialDescriptor("CircuitBreakerKind", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: CircuitBreakerKind) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): CircuitBreakerKind = CircuitBreakerKind.fromRaw(decoder.decodeString())
}

@Serializable
data class CircuitBreakerTripped(
    val kind: CircuitBreakerKind = CircuitBreakerKind.UNKNOWN,
    val at: Double = 0.0,
    val rounds: Int = 0,
    val elapsedMs: Double = 0.0,
    val limit: Int = 0,
)

@Serializable
data class TaskCircuitBreaker(
    val maxRounds: Int? = null,
    val maxDurationMinutes: Int? = null,
    val tripped: CircuitBreakerTripped? = null,
    val pausedMs: Double = 0.0,
)

/** 等待用户处理的任务事项。 */
@Serializable(with = TaskNeedSerializer::class)
sealed class TaskNeed {
    data class Person(val stepId: String, val roundId: String) : TaskNeed()
    data class Review(val stepId: String, val roundId: String) : TaskNeed()
    data class Asking(
        val stepId: String,
        val roundId: String,
        val sessionId: String,
        val hostId: String? = null,
        val hostName: String? = null,
        val projectPath: String? = null,
        /** What the step waits for an answer to (from host 0.1.103+); null for ordinary session requests. */
        val question: String? = null,
    ) : TaskNeed()
    data class Blocked(val stepId: String, val reason: BlockedReason) : TaskNeed()
    data class Stuck(val stepId: String, val roundId: String, val reason: StuckReason, val detail: String? = null) : TaskNeed()
    data class EndMerge(val stepId: String, val conflicts: List<String> = emptyList(), val error: String? = null) : TaskNeed()
    data class CircuitBreaker(
        val stepId: String,
        val reason: CircuitBreakerKind,
        val rounds: Int,
        val elapsedMs: Double,
        val limit: Int,
        val maxRounds: Int? = null,
        val maxDurationMinutes: Int? = null,
    ) : TaskNeed()
    data object Unknown : TaskNeed()

    /**
     * True when this need belongs to the task itself rather than an in-session permission/request
     * (includes `Asking` only when the step carries its own `question`).
     */
    val isOwnTaskNeed: Boolean
        get() = when (this) {
            is Asking -> !question.isNullOrBlank()
            Unknown -> false
            else -> true
        }

    val stepIdOrNull: String?
        get() = when (this) {
            is Person -> stepId
            is Review -> stepId
            is Asking -> stepId
            is Blocked -> stepId
            is Stuck -> stepId
            is EndMerge -> stepId
            is CircuitBreaker -> stepId.takeIf { it.isNotBlank() }
            Unknown -> null
        }
}

private object TaskNeedSerializer : KSerializer<TaskNeed> {
    override val descriptor = buildClassSerialDescriptor("TaskNeed")
    override fun serialize(encoder: Encoder, value: TaskNeed) {
        throw SerializationException("TaskNeed 仅用于解码")
    }

    override fun deserialize(decoder: Decoder): TaskNeed {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("TaskNeed 仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return TaskNeed.Unknown
        return when (obj.str("kind")) {
            "person" -> TaskNeed.Person(obj.str("stepId") ?: "", obj.str("roundId") ?: "")
            "review" -> TaskNeed.Review(obj.str("stepId") ?: "", obj.str("roundId") ?: "")
            "asking" -> TaskNeed.Asking(
                stepId = obj.str("stepId") ?: "",
                roundId = obj.str("roundId") ?: "",
                sessionId = obj.str("sessionId") ?: "",
                hostId = obj.str("hostId"),
                hostName = obj.str("hostName"),
                projectPath = obj.str("projectPath"),
                question = obj.str("question")?.takeIf { it.isNotBlank() },
            )
            "blocked" -> TaskNeed.Blocked(
                stepId = obj.str("stepId") ?: "",
                reason = ModelJson.decodeFromJsonElement<BlockedReason>(obj["reason"] ?: JsonNull),
            )
            "stuck" -> TaskNeed.Stuck(
                stepId = obj.str("stepId") ?: "",
                roundId = obj.str("roundId") ?: "",
                reason = ModelJson.decodeFromJsonElement<StuckReason>(obj["reason"] ?: JsonNull),
                detail = obj.str("detail"),
            )
            "end_merge" -> TaskNeed.EndMerge(
                stepId = obj.str("stepId") ?: "",
                conflicts = (obj["conflicts"] as? JsonArray)?.mapNotNull { (it as? kotlinx.serialization.json.JsonPrimitive)?.content }
                    ?: emptyList(),
                error = obj.str("error"),
            )
            "circuit_breaker" -> TaskNeed.CircuitBreaker(
                stepId = obj.str("stepId") ?: "",
                reason = CircuitBreakerKind.fromRaw(obj.str("reason")),
                rounds = obj.int("rounds") ?: 0,
                elapsedMs = obj.double("elapsedMs") ?: 0.0,
                limit = obj.int("limit") ?: 0,
                maxRounds = obj.int("maxRounds"),
                maxDurationMinutes = obj.int("maxDurationMinutes"),
            )
            else -> TaskNeed.Unknown
        }
    }
}

@Serializable
data class ArrowView(
    val from: String,
    val outcome: String,
    val to: List<String> = emptyList(),
    val back: Boolean = false,
    val taken: Int = 0,
    val limit: Int? = null,
)

@Serializable
data class TaskNote(
    val at: Double,
    val text: String,
)

/** A distinct historical round session for a workflow step, preserved across retries and reviews. */
@Serializable
data class StepRoundSessionRef(
    val roundId: String,
    val n: Int,
    val sessionId: String,
    val agentId: String? = null,
    val hostId: String? = null,
    val hostName: String? = null,
    val projectPath: String? = null,
    val generatedTitle: String? = null,
    val titleLocked: Boolean? = null,
)

@Serializable
data class TaskStepSummary(
    val id: String,
    val name: String,
    val state: StepState = StepState.NOT_REACHED,
    val question: String? = null,
    val rounds: Int = 0,
    val agentId: String? = null,
    val sessionId: String? = null,
    val roundSessions: List<StepRoundSessionRef>? = null,
    val hostId: String? = null,
    val hostName: String? = null,
    val projectPath: String? = null,
    val startedAt: Double? = null,
    val endedAt: Double? = null,
)

/** 任务来源会话。 */
@Serializable
data class TaskFrom(
    val sessionId: String,
)

/** 列表行中展示的任务摘要。 */
@Serializable
data class TaskSummary(
    val id: String,
    val projectPath: String,
    val title: String,
    val workflowId: String,
    val workflowName: String,
    val status: TaskStatus = TaskStatus.UNKNOWN,
    val end: TaskEnd? = null,
    val steps: List<TaskStepSummary> = emptyList(),
    val at: Int? = null,
    val needsYou: Boolean = false,
    val needKinds: List<String>? = null,
    val error: Boolean = false,
    val running: Boolean = false,
    val branch: String? = null,
    val worktreePath: String? = null,
    val agents: List<String> = emptyList(),
    val pinnedAt: Double? = null,
    @Serializable(with = PinScopeNullableSerializer::class)
    val pinScope: PinScope? = null,
    val archivedAt: Double? = null,
    val unread: Boolean = false,
    val createdAt: Double = 0.0,
    val updatedAt: Double = 0.0,
    val endedAt: Double? = null,
    val from: TaskFrom? = null,
) {
    /** True while this workflow task is actively running and has not been closed or archived. */
    val isActiveWorkflowTask: Boolean
        get() = archivedAt == null && status == TaskStatus.RUNNING && end == null

    /** True when pinned at any place. */
    val isPinned: Boolean get() = pinnedAt != null

    /** Effective pin place when pinned (absent or unknown reads as on its computer). */
    val effectivePinScope: PinScope? get() = if (pinnedAt != null) (pinScope ?: PinScope.GLOBAL) else null

    /** True when pinned globally in the top Pinned section. */
    val isPinnedGlobally: Boolean get() = pinnedAt != null && pinScope == PinScope.SIDEBAR

    /** True when pinned on its computer (absent or `"global"`). */
    val isPinnedOnComputer: Boolean get() = pinnedAt != null && (pinScope == null || pinScope == PinScope.GLOBAL)

    /** True when pinned at the top of its project. */
    val isPinnedInProject: Boolean get() = pinnedAt != null && pinScope == PinScope.PROJECT

    /** First step carrying a direct user question while this task is running (host 0.1.103+). */
    val askingQuestionStep: TaskStepSummary?
        get() = if (status == TaskStatus.RUNNING) {
            steps.firstOrNull { !it.question.isNullOrBlank() }
        } else {
            null
        }

    /**
     * True when this workflow task must appear in Needs you on its own (such as a step question,
     * review, person step, blocked/stuck state, unknown kind, or an asking step whose session is
     * not loaded on this device), rather than being represented solely by a waiting step session.
     */
    fun hasOwnBlockingTaskNeed(
        stepSessionWaits: Boolean,
        hasUnloadedNeedsYouStep: Boolean = !stepSessionWaits,
    ): Boolean {
        if (archivedAt != null || status != TaskStatus.RUNNING || !needsYou) return false
        val kinds = needKinds?.map { it.trim().lowercase(Locale.ROOT) }?.filter { it.isNotEmpty() }
        if (!kinds.isNullOrEmpty()) {
            if (kinds.any { it != "asking" }) return true
            if (stepSessionWaits) return false
            return hasUnloadedNeedsYouStep
        }
        return !stepSessionWaits
    }
}

/** Collapses a multi-line workflow step question into a clean single-line list preview. */
fun formatWorkflowQuestionPreview(question: String): String =
    question.lineSequence()
        .map { it.trim() }
        .filter { it.isNotEmpty() }
        .joinToString(" ")

/** 任务完整详情视图（JSON 与 [TaskSummary] 扁平共存，1:1 对照 TaskView.swift）。 */
@Serializable(with = TaskViewSerializer::class)
data class TaskView(
    val summary: TaskSummary,
    val text: String,
    val pace: Pace,
    val paceReason: String? = null,
    val workflow: Workflow,
    val workflowHash: String,
    val pins: Map<String, StepPick> = emptyMap(),
    val notes: List<TaskNote> = emptyList(),
    val rounds: List<RoundView> = emptyList(),
    val waiting: List<WaitingView> = emptyList(),
    val arrows: List<ArrowView> = emptyList(),
    val needs: List<TaskNeed> = emptyList(),
    val from: TaskFrom? = null,
    val circuitBreaker: TaskCircuitBreaker? = null,
    val deliverables: List<TaskDeliveryEntry.Deliverable>? = null,
    /** Worktrees of its parallel branches that stayed on disk when it ended; null from an older host. */
    val keptWorktrees: List<TaskKeptWorktree>? = null,
) {
    val id: String get() = summary.id
    val title: String get() = summary.title
    val status: TaskStatus get() = summary.status
}

/** `TaskView` 的领域别名。 */
typealias WorkflowTask = TaskView

private object TaskViewSerializer : KSerializer<TaskView> {
    override val descriptor = buildClassSerialDescriptor("TaskView")

    override fun serialize(encoder: Encoder, value: TaskView) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("TaskView 仅支持 JSON")
        val base = ModelJson.encodeToJsonElement(value.summary) as JsonObject
        val merged = LinkedHashMap(base)
        merged["text"] = kotlinx.serialization.json.JsonPrimitive(value.text)
        merged["pace"] = kotlinx.serialization.json.JsonPrimitive(value.pace.rawValue)
        value.paceReason?.let { merged["paceReason"] = kotlinx.serialization.json.JsonPrimitive(it) }
        merged["workflow"] = ModelJson.encodeToJsonElement(value.workflow)
        merged["workflowHash"] = kotlinx.serialization.json.JsonPrimitive(value.workflowHash)
        merged["pins"] = ModelJson.encodeToJsonElement(value.pins)
        merged["notes"] = ModelJson.encodeToJsonElement(value.notes)
        merged["rounds"] = ModelJson.encodeToJsonElement(value.rounds)
        merged["waiting"] = ModelJson.encodeToJsonElement(value.waiting)
        merged["arrows"] = ModelJson.encodeToJsonElement(value.arrows)
        value.from?.let { merged["from"] = ModelJson.encodeToJsonElement(it) }
        jsonEncoder.encodeJsonElement(JsonObject(merged))
    }

    override fun deserialize(decoder: Decoder): TaskView {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("TaskView 仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("TaskView 必须是 JSON 对象")
        val summary = ModelJson.decodeFromJsonElement<TaskSummary>(obj)
        val deliverables = (obj["deliverables"] as? JsonArray)?.mapNotNull {
            runCatching { ModelJson.decodeFromJsonElement<TaskDeliveryEntry.Deliverable>(it) }.getOrNull()
        }
        return TaskView(
            summary = summary,
            text = obj.str("text") ?: "",
            pace = Pace.fromRaw(obj.str("pace")),
            paceReason = obj.str("paceReason"),
            workflow = ModelJson.decodeFromJsonElement<Workflow>(
                obj["workflow"] ?: throw SerializationException("TaskView 缺少 workflow"),
            ),
            workflowHash = obj.str("workflowHash") ?: "",
            pins = obj["pins"]?.takeIf { it !is JsonNull }
                ?.let { ModelJson.decodeFromJsonElement<Map<String, StepPick>>(it) } ?: emptyMap(),
            notes = obj["notes"]?.takeIf { it !is JsonNull }
                ?.let { ModelJson.decodeFromJsonElement<List<TaskNote>>(it) } ?: emptyList(),
            rounds = obj["rounds"]?.takeIf { it !is JsonNull }
                ?.let { ModelJson.decodeFromJsonElement<List<RoundView>>(it) } ?: emptyList(),
            waiting = obj["waiting"]?.takeIf { it !is JsonNull }
                ?.let { ModelJson.decodeFromJsonElement<List<WaitingView>>(it) } ?: emptyList(),
            arrows = obj["arrows"]?.takeIf { it !is JsonNull }
                ?.let { ModelJson.decodeFromJsonElement<List<ArrowView>>(it) } ?: emptyList(),
            needs = obj["needs"]?.takeIf { it !is JsonNull }
                ?.let { ModelJson.decodeFromJsonElement<List<TaskNeed>>(it) } ?: emptyList(),
            from = obj["from"]?.takeIf { it !is JsonNull }
                ?.let { ModelJson.decodeFromJsonElement<TaskFrom>(it) },
            circuitBreaker = obj["circuitBreaker"]?.takeIf { it !is JsonNull }
                ?.let { runCatching { ModelJson.decodeFromJsonElement<TaskCircuitBreaker>(it) }.getOrNull() },
            deliverables = deliverables,
            keptWorktrees = (obj["keptWorktrees"] as? JsonArray)?.mapNotNull {
                runCatching { ModelJson.decodeFromJsonElement<TaskKeptWorktree>(it) }.getOrNull()
            },
        )
    }
}

/** 启动新 Workflow 任务的请求负载。 */
@Serializable
data class TaskStart(
    val projectPath: String,
    val workflowId: String,
    val text: String,
    val title: String? = null,
    val pace: Pace = Pace.BALANCED,
    val paceReason: String? = null,
    val agentId: String,
    val options: Map<String, ConfigValue> = emptyMap(),
    val pins: Map<String, StepPick>? = null,
    val worktree: Worktree? = null,
    val from: TaskFrom? = null,
) {
    @Serializable
    data class Worktree(
        val base: String,
        val branch: String? = null,
    )

    fun toJson(): JsonObject = buildJsonObject {
        put("projectPath", projectPath)
        put("workflowId", workflowId)
        put("text", text)
        title?.let { put("title", it) }
        put("pace", pace.rawValue)
        paceReason?.let { put("paceReason", it) }
        put("agentId", agentId)
        put("options", JsonObject(options.mapValues { it.value.toJsonElement() }))
        pins?.let { map -> put("pins", JsonObject(map.mapValues { it.value.toWireJson() })) }
        worktree?.let { wt ->
            put("worktree", buildJsonObject {
                put("base", wt.base)
                wt.branch?.let { put("branch", it) }
            })
        }
        from?.let { put("from", buildJsonObject { put("sessionId", it.sessionId) }) }
    }
}

@Serializable
data class CheckLine(
    val check: String,
    val ok: Boolean,
    val detail: String? = null,
)

@Serializable(with = CheckNextSerializer::class)
sealed class CheckNext {
    data object Review : CheckNext()
    data class Pick(val steps: List<String>) : CheckNext()
    data class Start(val steps: List<String>) : CheckNext()
    data class Wait(val steps: List<String>) : CheckNext()
    data class Person(val steps: List<String>) : CheckNext()
    data class End(val end: TaskEnd) : CheckNext()
    data object Retry : CheckNext()
    data object Stuck : CheckNext()
    data object Unknown : CheckNext()
}

private object CheckNextSerializer : KSerializer<CheckNext> {
    override val descriptor = buildClassSerialDescriptor("CheckNext")
    override fun serialize(encoder: Encoder, value: CheckNext) = throw SerializationException("CheckNext 仅用于解码")
    override fun deserialize(decoder: Decoder): CheckNext {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("CheckNext 仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return CheckNext.Unknown
        fun steps(): List<String> = (obj["steps"] as? JsonArray)
            ?.mapNotNull { (it as? kotlinx.serialization.json.JsonPrimitive)?.content } ?: emptyList()
        return when (obj.str("kind")) {
            "review" -> CheckNext.Review
            "pick" -> CheckNext.Pick(steps())
            "start" -> CheckNext.Start(steps())
            "wait" -> CheckNext.Wait(steps())
            "person" -> CheckNext.Person(steps())
            "end" -> CheckNext.End(TaskEnd.fromRaw(obj.str("end")))
            "retry" -> CheckNext.Retry
            "stuck" -> CheckNext.Stuck
            else -> CheckNext.Unknown
        }
    }
}

// ============================================================================
// Workflow 建议卡片与任务交付条目（对照 WorkflowSuggestion.swift）
// ============================================================================

/** Agent 在会话中发出的 Workflow 建议卡片（`start` 启动任务 或 `save` 保存草稿）。 */
@Serializable
data class WorkflowSuggestion(
    val id: String,
    val sessionId: String,
    val purpose: Purpose = Purpose.UNKNOWN,
    val source: Source = Source.Unknown,
    val workflow: Workflow,
    val hash: String = "",
    val approves: Boolean = false,
    val task: String = "",
    val title: String? = null,
    val pace: Pace = Pace.BALANCED,
    val paceReason: String? = null,
    val agentId: String = "",
    val tools: List<Tool> = emptyList(),
    val facts: Facts = Facts(),
    val answer: Answer = Answer.Waiting,
    val device: FromDevice? = null,
    val createdAt: Double = 0.0,
) {
    @Serializable(with = SuggestionPurposeSerializer::class)
    enum class Purpose(val rawValue: String) {
        START("start"),
        SAVE("save"),
        UNKNOWN("unknown");

        companion object {
            fun fromRaw(raw: String?): Purpose = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
        }
    }

    @Serializable(with = SuggestionSourceSerializer::class)
    sealed class Source {
        data class Library(val workflowId: String) : Source()
        data class Marketplace(
            val listingId: String,
            val version: String,
            val handle: String,
            val slug: String,
            val official: Boolean,
            val installs: Int? = null,
        ) : Source()
        data class Draft(val draftId: String) : Source()
        data object Unknown : Source()
    }

    @Serializable(with = SuggestionToolSerializer::class)
    data class Tool(
        val kind: String,
        val ref: String,
        val title: String,
        val description: String? = null,
        val setup: String = "none",
        val server: CatalogServer? = null,
    )

    @Serializable
    data class Facts(
        val pastMs: Double? = null,
        val runs: Int = 0,
        val worktree: Boolean? = null,
    )

    @Serializable
    data class Progress(
        val item: Item,
        val state: State = State.UNKNOWN,
        val error: String? = null,
    ) {
        @Serializable(with = ProgressItemSerializer::class)
        sealed class Item {
            data class Connected(val ref: String, val title: String) : Item()
            data class Add(val name: String, val version: String) : Item()
            data class Install(val ref: String, val tool: String, val title: String) : Item()
            data class Start(val step: String) : Item()
            data object Unknown : Item()
        }

        @Serializable(with = ProgressStateSerializer::class)
        enum class State(val rawValue: String) {
            WAITING("waiting"),
            RUNNING("running"),
            DONE("done"),
            FAILED("failed"),
            UNKNOWN("unknown");

            companion object {
                fun fromRaw(raw: String?): State = entries.firstOrNull { it.rawValue == raw } ?: UNKNOWN
            }
        }
    }

    @Serializable(with = SuggestionAnswerSerializer::class)
    sealed class Answer {
        data object Waiting : Answer()
        data class Starting(val items: List<Progress>) : Answer()
        data class Failed(val items: List<Progress>) : Answer()
        data class Started(val taskId: String, val items: List<Progress>) : Answer()
        data object Declined : Answer()
        data class Saved(val workflowId: String) : Answer()
        data object NotSaved : Answer()
        data class Superseded(val replacedBy: String, val at: Double = 0.0) : Answer()
        data class Revoked(val by: String, val reason: String? = null, val at: Double = 0.0) : Answer()
        data object Unknown : Answer()
    }

    enum class Reply(val rawValue: String) {
        START("start"),
        DECLINE("decline"),
        ANOTHER("another"),
        RECONSIDER("reconsider"),
        SAVE("save"),
        NOT_SAVE("not_save"),
    }

    companion object {
        fun fromEvent(json: JsonElement?): WorkflowSuggestion? {
            if (json.str("type") != "workflows.suggestion") return null
            val suggestionEl = (json as? JsonObject)?.get("suggestion") ?: return null
            return runCatching { ModelJson.decodeFromJsonElement<WorkflowSuggestion>(suggestionEl) }.getOrNull()
        }
    }
}

private object SuggestionPurposeSerializer : KSerializer<WorkflowSuggestion.Purpose> {
    override val descriptor = PrimitiveSerialDescriptor("SuggestionPurpose", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: WorkflowSuggestion.Purpose) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): WorkflowSuggestion.Purpose =
        WorkflowSuggestion.Purpose.fromRaw(decoder.decodeString())
}

private object SuggestionSourceSerializer : KSerializer<WorkflowSuggestion.Source> {
    override val descriptor = buildClassSerialDescriptor("SuggestionSource")
    override fun serialize(encoder: Encoder, value: WorkflowSuggestion.Source) =
        throw SerializationException("WorkflowSuggestion.Source 仅用于解码")

    override fun deserialize(decoder: Decoder): WorkflowSuggestion.Source {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return WorkflowSuggestion.Source.Unknown
        return when (obj.str("kind")) {
            "library" -> WorkflowSuggestion.Source.Library(obj.str("workflowId") ?: "")
            "marketplace" -> WorkflowSuggestion.Source.Marketplace(
                listingId = obj.str("listingId") ?: "",
                version = obj.str("version") ?: "",
                handle = obj.str("handle") ?: "",
                slug = obj.str("slug") ?: "",
                official = obj.bool("official") ?: false,
                installs = obj.int("installs"),
            )
            "draft" -> WorkflowSuggestion.Source.Draft(obj.str("draftId") ?: "")
            else -> WorkflowSuggestion.Source.Unknown
        }
    }
}

private object SuggestionToolSerializer : KSerializer<WorkflowSuggestion.Tool> {
    override val descriptor = buildClassSerialDescriptor("SuggestionTool")
    override fun serialize(encoder: Encoder, value: WorkflowSuggestion.Tool) =
        throw SerializationException("WorkflowSuggestion.Tool 仅用于解码")

    override fun deserialize(decoder: Decoder): WorkflowSuggestion.Tool {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("Tool 必须是对象")
        return WorkflowSuggestion.Tool(
            kind = obj.str("kind") ?: "",
            ref = obj.str("ref") ?: "",
            title = obj.str("title") ?: "",
            description = obj.str("description"),
            setup = obj.str("setup") ?: "none",
            server = obj["server"]?.takeIf { it !is JsonNull }?.let {
                runCatching { ModelJson.decodeFromJsonElement<CatalogServer>(it) }.getOrNull()
            },
        )
    }
}

private object ProgressItemSerializer : KSerializer<WorkflowSuggestion.Progress.Item> {
    override val descriptor = buildClassSerialDescriptor("ProgressItem")
    override fun serialize(encoder: Encoder, value: WorkflowSuggestion.Progress.Item) =
        throw SerializationException("Progress.Item 仅用于解码")

    override fun deserialize(decoder: Decoder): WorkflowSuggestion.Progress.Item {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return WorkflowSuggestion.Progress.Item.Unknown
        return when (obj.str("kind")) {
            "connected" -> WorkflowSuggestion.Progress.Item.Connected(obj.str("ref") ?: "", obj.str("title") ?: "")
            "add" -> WorkflowSuggestion.Progress.Item.Add(obj.str("name") ?: "", obj.str("version") ?: "")
            "install" -> WorkflowSuggestion.Progress.Item.Install(
                obj.str("ref") ?: "", obj.str("tool") ?: "", obj.str("title") ?: "",
            )
            "start" -> WorkflowSuggestion.Progress.Item.Start(obj.str("step") ?: "")
            else -> WorkflowSuggestion.Progress.Item.Unknown
        }
    }
}

private object ProgressStateSerializer : KSerializer<WorkflowSuggestion.Progress.State> {
    override val descriptor = PrimitiveSerialDescriptor("ProgressState", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: WorkflowSuggestion.Progress.State) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): WorkflowSuggestion.Progress.State =
        WorkflowSuggestion.Progress.State.fromRaw(decoder.decodeString())
}

private object SuggestionAnswerSerializer : KSerializer<WorkflowSuggestion.Answer> {
    override val descriptor = buildClassSerialDescriptor("SuggestionAnswer")
    override fun serialize(encoder: Encoder, value: WorkflowSuggestion.Answer) =
        throw SerializationException("Suggestion.Answer 仅用于解码")

    override fun deserialize(decoder: Decoder): WorkflowSuggestion.Answer {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: return WorkflowSuggestion.Answer.Unknown
        fun items(): List<WorkflowSuggestion.Progress> = obj["items"]?.takeIf { it !is JsonNull }?.let {
            ModelJson.decodeFromJsonElement<List<WorkflowSuggestion.Progress>>(it)
        } ?: emptyList()
        return when (obj.str("kind")) {
            "waiting" -> WorkflowSuggestion.Answer.Waiting
            "starting" -> WorkflowSuggestion.Answer.Starting(items())
            "failed" -> WorkflowSuggestion.Answer.Failed(items())
            "started" -> WorkflowSuggestion.Answer.Started(obj.str("taskId") ?: "", items())
            "declined" -> WorkflowSuggestion.Answer.Declined
            "saved" -> WorkflowSuggestion.Answer.Saved(obj.str("workflowId") ?: "")
            "not_saved" -> WorkflowSuggestion.Answer.NotSaved
            "superseded" -> WorkflowSuggestion.Answer.Superseded(
                replacedBy = obj.str("replacedBy") ?: "",
                at = obj.double("at") ?: 0.0,
            )
            "revoked" -> WorkflowSuggestion.Answer.Revoked(
                by = obj.str("by") ?: "",
                reason = obj.str("reason")?.takeIf { it.isNotBlank() },
                at = obj.double("at") ?: 0.0,
            )
            else -> WorkflowSuggestion.Answer.Unknown
        }
    }
}

/** Workflow 任务结束后回传到源会话的交付汇总条目。 */
@Serializable
data class TaskDeliveryEntry(
    val id: String,
    val taskId: String,
    val title: String,
    val status: Status,
    val steps: Int = 0,
    val durationMs: Double = 0.0,
    val deliverables: List<Deliverable> = emptyList(),
    val written: Written? = null,
    val publishAsked: Double? = null,
) {
    @Serializable
    enum class Status {
        @SerialName("done") DONE,
        @SerialName("dropped") DROPPED,
        @SerialName("cancelled") CANCELLED,
    }

    @Serializable(with = DeliverableSerializer::class)
    sealed class Deliverable {
        data class PullRequest(val url: String) : Deliverable()
        data class Document(val artifactId: String, val version: Int, val title: String) : Deliverable()
        data class File(val title: String, val detail: String? = null, val path: String) : Deliverable()
        data class Link(val title: String, val detail: String? = null, val url: String) : Deliverable()
    }

    @Serializable
    data class Written(val agentId: String)
}

private object DeliverableSerializer : KSerializer<TaskDeliveryEntry.Deliverable> {
    override val descriptor = buildClassSerialDescriptor("Deliverable")
    override fun serialize(encoder: Encoder, value: TaskDeliveryEntry.Deliverable) =
        throw SerializationException("Deliverable 仅用于解码")

    override fun deserialize(decoder: Decoder): TaskDeliveryEntry.Deliverable {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("仅支持 JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("Deliverable 必须是对象")
        return when (val kind = obj.str("kind")) {
            "pull_request" -> TaskDeliveryEntry.Deliverable.PullRequest(
                obj.str("url") ?: throw SerializationException("缺少 url"),
            )
            "document" -> TaskDeliveryEntry.Deliverable.Document(
                artifactId = obj.str("artifactId") ?: throw SerializationException("缺少 artifactId"),
                version = obj.int("version") ?: throw SerializationException("缺少 version"),
                title = obj.str("title") ?: "",
            )
            "file" -> TaskDeliveryEntry.Deliverable.File(
                title = obj.str("title") ?: "",
                detail = obj.str("detail"),
                path = obj.str("path") ?: throw SerializationException("缺少 path"),
            )
            "link" -> TaskDeliveryEntry.Deliverable.Link(
                title = obj.str("title") ?: "",
                detail = obj.str("detail"),
                url = obj.str("url") ?: throw SerializationException("缺少 url"),
            )
            else -> throw SerializationException("未知 deliverable kind: $kind")
        }
    }
}
