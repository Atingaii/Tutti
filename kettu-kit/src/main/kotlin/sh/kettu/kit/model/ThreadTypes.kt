package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.Transient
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
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.jsonObjNullable
import sh.kettu.kit.core.str
import kotlin.math.abs
import kotlin.math.round
import kotlin.math.roundToInt

// ============================================================================
// 对话流条目模型（1:1 对照 ThreadEntry.swift 与 ThreadRequests.swift）
// ============================================================================

/**
 * A single entry in a session's conversation thread.
 * Unknown or undecodable entries fall back safely to [Unsupported] so the thread never crashes.
 */
abstract class ThreadEntry {
    abstract val id: String

    data class User(val entry: UserEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Agent(val entry: AgentEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Thought(val entry: ThoughtEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Tool(val entry: ToolEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Subagent(val entry: SubagentEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Plan(val entry: PlanEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Notice(val entry: NoticeEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Compaction(val entry: CompactionEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class TurnEnd(val entry: TurnEndEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Git(val entry: GitEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Artifact(val entry: ArtifactEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class DeviceAccess(val entry: DeviceAccessEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class ProjectMcp(val entry: ProjectMcpEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Takeover(val entry: TakeoverEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class HostRequest(val entry: HostRequestEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Memory(val entry: MemoryWriteEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class ControlAsk(val entry: ControlAskEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class ControlNote(val entry: ControlNoteEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class ProjectHooks(val entry: ProjectHooksEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class ProblemReport(val entry: ProblemReportEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class MarketPublish(val entry: MarketPublishEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class SettingsChange(val entry: SettingsChangeEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class SurfaceAccess(val entry: SurfaceAccessEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class TaskDelivery(val entry: TaskDeliveryEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class PluginDenial(val entry: PluginDenialEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class McpChange(val entry: McpChangeEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class BotDispatch(val entry: BotDispatchEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class BotHandoff(val entry: BotHandoffEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class BotChange(val entry: BotChangeEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class BotTargetAccess(val entry: BotTargetAccessEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class BotSshAccess(val entry: BotSshAccessEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class BotWorkRequest(val entry: BotWorkRequestEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class BotChannelReply(val entry: BotChannelReplyEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class BotReceipt(val entry: BotReceiptEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class BotNotice(val entry: BotNoticeEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class BotEvent(val entry: BotEventEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class BotDelivery(val entry: BotDeliveryEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class RoutineChange(val entry: RoutineChangeEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class GenUi(val entry: GenUiEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class SshAccess(val entry: SshAccessEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class SshExec(val entry: SshExecEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class SshAlert(val entry: SshAlertEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Decision(val entry: DecisionEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class SwarmReceipt(override val id: String) : ThreadEntry()
    data class RemoteDelegation(val entry: RemoteDelegationEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class FileAccess(val entry: FileAccessEntry) : ThreadEntry() { override val id: String get() = entry.id }
    data class Unsupported(override val id: String, val kind: String) : ThreadEntry()

    /** 若该条目包含尚未回答的用户请求，转换为统一的 [ThreadRequest]；否则返回 null。 */
    fun toPendingRequest(
        liveDelivery: ((requestId: String) -> sh.kettu.kit.model.BotDelivery?)? = null,
    ): ThreadRequest? = when (this) {
        is Tool -> {
            val pending = entry.permission ?: return null
            when {
                pending.elicitation != null -> ThreadRequest.Elicitation(entry, pending, pending.elicitation)
                pending.plan != null -> ThreadRequest.PlanApproval(entry, pending, pending.plan)
                !pending.questions.isNullOrEmpty() -> ThreadRequest.Questions(entry, pending, pending.questions)
                else -> ThreadRequest.Permission(entry, pending)
            }
        }
        is DeviceAccess -> if (entry.decision == null) ThreadRequest.DeviceAccess(entry) else null
        is ProjectMcp -> if (entry.decision == null && entry.notice != true) ThreadRequest.ProjectMcp(entry) else null
        is McpChange -> if (entry.outcome == null) ThreadRequest.McpChange(entry) else null
        is HostRequest -> if (entry.answer == null) ThreadRequest.HostAccess(entry) else null
        is Memory -> if (
            (entry.layer == MemoryWriteEntry.Layer.GLOBAL || entry.layer == MemoryWriteEntry.Layer.BOT) &&
            entry.status == MemoryWriteEntry.Status.PROPOSED
        ) {
            ThreadRequest.MemoryProposal(entry)
        } else {
            null
        }
        is ControlAsk -> if (entry.outcome == null) ThreadRequest.ControlStep(entry) else null
        is ProjectHooks -> if (entry.decision == null) ThreadRequest.ProjectHooks(entry) else null
        is ProblemReport -> if (entry.outcome == null) ThreadRequest.ProblemReport(entry) else null
        is MarketPublish -> if (entry.outcome == null) ThreadRequest.MarketPublish(entry) else null
        is SettingsChange -> if (entry.asked && entry.outcome == null) ThreadRequest.SettingsChange(entry) else null
        is SurfaceAccess -> if (entry.decision == null) ThreadRequest.SurfaceAccess(entry) else null
        is BotChange -> if (entry.outcome == null) ThreadRequest.BotChange(entry) else null
        is BotTargetAccess -> if (entry.outcome == null) ThreadRequest.BotTargetAccess(entry) else null
        is BotSshAccess -> if (entry.outcome == null) ThreadRequest.BotSshAccess(entry) else null
        is BotChannelReply -> if (entry.state == BotChannelReplyEntry.State.WAITING) ThreadRequest.BotChannelReply(entry) else null
        is BotWorkRequest -> if (entry.waits) ThreadRequest.BotWorkRequest(entry) else null
        is BotDelivery -> {
            val resolved = liveDelivery?.invoke(entry.requestId) ?: entry.delivery
            if (resolved.waits) {
                ThreadRequest.BotDelivery(if (resolved === entry.delivery) entry else entry.copy(delivery = resolved))
            } else {
                null
            }
        }
        is RoutineChange -> if (entry.outcome == null) ThreadRequest.RoutineChange(entry) else null
        is GenUi -> if (entry.status == GenUiStatus.WAITING) ThreadRequest.GenUi(entry) else null
        is SshAccess -> if (entry.outcome == null) ThreadRequest.SshAccess(entry) else null
        is SshExec -> when (entry.phase) {
            SshExecPhase.PENDING_EXEC -> ThreadRequest.SshExec(entry)
            SshExecPhase.PENDING_ROLLOUT -> ThreadRequest.SshRollout(entry)
            else -> null
        }
        is Decision -> if (entry.isWaiting && entry.blocking) ThreadRequest.Decision(entry) else null
        is FileAccess -> if (entry.isWaiting) ThreadRequest.FileAccess(entry) else null
        else -> null
    }

    companion object {
        private inline fun <reified T> decodeEntry(
            json: JsonObject,
            id: String,
            kind: String,
            wrap: (T) -> ThreadEntry,
        ): ThreadEntry =
            runCatching { wrap(ModelJson.decodeFromJsonElement<T>(json)) }
                .getOrElse { Unsupported(id = id, kind = kind) }

        /** 从主机原始 JSON 对象解码对话条目；异常或未知 kind 降级为 [Unsupported]。 */
        fun fromJson(json: JsonObject): ThreadEntry {
            val id = json.str("id") ?: ""
            val kind = json.str("kind") ?: ""

            return when (kind) {
                "user" -> runCatching { User(UserEntry.fromJson(json)) }
                    .getOrElse { Unsupported(id = id, kind = kind) }
                "agent" -> decodeEntry<AgentEntry>(json, id, kind) { Agent(it) }
                "thought" -> decodeEntry<ThoughtEntry>(json, id, kind) { Thought(it) }
                "tool" -> decodeEntry<ToolEntry>(json, id, kind) { Tool(it) }
                "subagent", "session_started" -> decodeEntry<SubagentEntry>(json, id, kind) { Subagent(it) }
                "plan" -> decodeEntry<PlanEntry>(json, id, kind) { Plan(it) }
                "notice" -> decodeEntry<NoticeEntry>(json, id, kind) { Notice(it) }
                "compaction" -> decodeEntry<CompactionEntry>(json, id, kind) { Compaction(it) }
                "turn_end" -> decodeEntry<TurnEndEntry>(json, id, kind) { TurnEnd(it) }
                "git" -> decodeEntry<GitEntry>(json, id, kind) { Git(it) }
                "artifact" -> decodeEntry<ArtifactEntry>(json, id, kind) { Artifact(it) }
                "device_access" -> decodeEntry<DeviceAccessEntry>(json, id, kind) { DeviceAccess(it) }
                "project_mcp" -> decodeEntry<ProjectMcpEntry>(json, id, kind) { ProjectMcp(it) }
                "takeover" -> decodeEntry<TakeoverEntry>(json, id, kind) { Takeover(it) }
                "memory" -> decodeEntry<MemoryWriteEntry>(json, id, kind) { Memory(it) }
                "control_ask" -> decodeEntry<ControlAskEntry>(json, id, kind) { ControlAsk(it) }
                "control_note" -> decodeEntry<ControlNoteEntry>(json, id, kind) { ControlNote(it) }
                "project_hooks" -> decodeEntry<ProjectHooksEntry>(json, id, kind) { ProjectHooks(it) }
                "problem_report" -> decodeEntry<ProblemReportEntry>(json, id, kind) { ProblemReport(it) }
                "market_publish" -> decodeEntry<MarketPublishEntry>(json, id, kind) { MarketPublish(it) }
                "settings_change" -> decodeEntry<SettingsChangeEntry>(json, id, kind) { SettingsChange(it) }
                "surface_access" -> decodeEntry<SurfaceAccessEntry>(json, id, kind) { SurfaceAccess(it) }
                "task_delivery" -> decodeEntry<TaskDeliveryEntry>(json, id, kind) { TaskDelivery(it) }
                "plugin_denial" -> decodeEntry<PluginDenialEntry>(json, id, kind) { PluginDenial(it) }
                "mcp_change" -> decodeEntry<McpChangeEntry>(json, id, kind) { McpChange(it) }
                "bot_dispatch" -> decodeEntry<BotDispatchEntry>(json, id, kind) { BotDispatch(it) }
                "bot_handoff" -> decodeEntry<BotHandoffEntry>(json, id, kind) { BotHandoff(it) }
                "bot_change" -> decodeEntry<BotChangeEntry>(json, id, kind) { BotChange(it) }
                "bot_target_access" -> decodeEntry<BotTargetAccessEntry>(json, id, kind) { BotTargetAccess(it) }
                "bot_ssh_access" -> decodeEntry<BotSshAccessEntry>(json, id, kind) { BotSshAccess(it) }
                "bot_work_request" -> decodeEntry<BotWorkRequestEntry>(json, id, kind) { BotWorkRequest(it) }
                "bot_channel_reply" -> decodeEntry<BotChannelReplyEntry>(json, id, kind) { BotChannelReply(it) }
                "bot_receipt" -> decodeEntry<BotReceiptEntry>(json, id, kind) { BotReceipt(it) }
                "bot_notice" -> decodeEntry<BotNoticeEntry>(json, id, kind) { BotNotice(it) }
                "bot_event" -> decodeEntry<BotEventEntry>(json, id, kind) { BotEvent(it) }
                "bot_delivery" -> decodeEntry<BotDeliveryEntry>(json, id, kind) { BotDelivery(it) }
                "routine_change" -> decodeEntry<RoutineChangeEntry>(json, id, kind) { RoutineChange(it) }
                "ssh_access" -> decodeEntry<SshAccessEntry>(json, id, kind) { SshAccess(it) }
                "ssh_exec" -> decodeEntry<SshExecEntry>(json, id, kind) { SshExec(it) }
                "ssh_alert" -> decodeEntry<SshAlertEntry>(json, id, kind) { SshAlert(it) }
                "genui" -> runCatching { GenUi(GenUiEntry.fromJson(json)) }
                    .getOrElse { Unsupported(id = id, kind = kind) }
                "decision" -> runCatching { Decision(DecisionEntry.fromJson(json)) }
                    .getOrElse { Unsupported(id = id, kind = kind) }
                "swarm_receipt" -> SwarmReceipt(id = id)
                "remote_delegation" -> decodeEntry<RemoteDelegationEntry>(json, id, kind) { RemoteDelegation(it) }
                "file_access" -> decodeEntry<FileAccessEntry>(json, id, kind) { FileAccess(it) }
                "session_message" -> decodeEntry<SessionMessageWire>(json, id, kind) { msg ->
                    User(UserEntry(id = msg.id, content = msg.content, from = msg.sender))
                }
                "browser_origin", "computer_app", "computer_setup" -> {
                    HostRequestEntry.fromJson(kind, json)?.let { HostRequest(it) }
                        ?: Unsupported(id = id, kind = kind)
                }
                else -> Unsupported(id = id, kind = kind)
            }
        }
    }
}

/** 统一聚合所有需要用户交互/审批的请求类型（便于 UI 层统一呈现待办卡片与提醒）。 */
sealed class ThreadRequest {
    abstract val id: String

    /** 普通工具权限审批。 */
    data class Permission(val tool: ToolEntry, val permission: PendingPermission) : ThreadRequest() {
        override val id: String get() = tool.id
    }

    /** Agent 多步提问卡片。 */
    data class Questions(
        val tool: ToolEntry,
        val permission: PendingPermission,
        val questions: List<PendingQuestion>,
    ) : ThreadRequest() {
        override val id: String get() = tool.id
    }

    /** Plan 审批卡片（可带与上一版本的 diff）。 */
    data class PlanApproval(
        val tool: ToolEntry,
        val permission: PendingPermission,
        val plan: PendingPermission.Plan,
    ) : ThreadRequest() {
        override val id: String get() = tool.id
    }

    /** MCP 服务器请求（动态表单或外链授权）。 */
    data class Elicitation(
        val tool: ToolEntry,
        val permission: PendingPermission,
        val elicitation: PendingElicitation,
    ) : ThreadRequest() {
        override val id: String get() = tool.id
    }

    /** 请求使用移动设备。 */
    data class DeviceAccess(val entry: DeviceAccessEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** 请求启用项目目录声明的 MCP 服务器。 */
    data class ProjectMcp(val entry: ProjectMcpEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** Agent-proposed addition or toggle of library MCP servers. */
    data class McpChange(val entry: McpChangeEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** 请求打开新网站、操作桌面应用或完成电脑控制权限设置。 */
    data class HostAccess(val entry: HostRequestEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** Agent 提议写入全局记忆。 */
    data class MemoryProposal(val entry: MemoryWriteEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** Agent 请人工完成需要真人的操作步骤（如登录、验证码）。 */
    data class ControlStep(val entry: ControlAskEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** 请求允许项目目录声明的 Hooks。 */
    data class ProjectHooks(val entry: ProjectHooksEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** Agent 起草的问题反馈待用户确认发送。 */
    data class ProblemReport(val entry: ProblemReportEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** 请求向 Kettu Marketplace 发布/下架条目。 */
    data class MarketPublish(val entry: MarketPublishEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** 请求修改 Kettu 设置项。 */
    data class SettingsChange(val entry: SettingsChangeEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** 请求访问用户打开的终端或浏览器标签页。 */
    data class SurfaceAccess(val entry: SurfaceAccessEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** Agent 建议启动或保存的 Workflow 卡片。 */
    data class WorkflowProposal(val suggestion: WorkflowSuggestion) : ThreadRequest() {
        override val id: String get() = suggestion.id
    }

    /** Blocking macOS protected file access permission card (`request_file_access`). */
    data class FileAccess(val entry: FileAccessEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** Agent-proposed Bot create/update/delete/role-edit confirmation card. */
    data class BotChange(val entry: BotChangeEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** In-session Bot request for access to an unauthorized project, folder, or computer. */
    data class BotTargetAccess(val entry: BotTargetAccessEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** In-session Bot request for access to a managed SSH server. */
    data class BotSshAccess(val entry: BotSshAccessEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** External channel group reply awaiting owner review before sending. */
    data class BotChannelReply(val entry: BotChannelReplyEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** Work session permission escalated into its parent Bot conversation. */
    data class BotWorkRequest(val entry: BotWorkRequestEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** Code delivery card awaiting owner action (push PR / merge / discard / continue). */
    data class BotDelivery(val entry: BotDeliveryEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** Agent-proposed routine create/update/delete/run confirmation card. */
    data class RoutineChange(val entry: RoutineChangeEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** Blocking in-session GenUI card awaiting user submission or dismissal. */
    data class GenUi(val entry: GenUiEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** 普通会话请求授权访问托管 SSH 服务器租约。 */
    data class SshAccess(val entry: SshAccessEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** 普通会话请求审批托管 SSH 命令执行（`pending_exec` 阶段）。 */
    data class SshExec(val entry: SshExecEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** 普通会话试跑完成后等待确认继续全量或中止（`pending_rollout` 阶段）。 */
    data class SshRollout(val entry: SshExecEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }

    /** Visual decision card waiting for the user to pick an option, revise, or decline. */
    data class Decision(val entry: DecisionEntry) : ThreadRequest() {
        override val id: String get() = entry.id
    }
}

/** 内部解码用的跨会话消息结构。 */
@Serializable
private data class SessionMessageWire(
    val id: String,
    val content: List<UserContent>,
    val senderId: String? = null,
    val from: FromSession? = null,
) {
    val sender: FromSession? get() = from ?: senderId?.let { FromSession(sessionId = it, title = null) }
}

/** Structured Kettu system event carried on a `user` entry (update resume, retry, file access, decision). */
sealed class FromKettuEvent {
    data class Resumed(
        val reason: String,
        val waiting: String? = null,
        val version: String? = null,
    ) : FromKettuEvent()

    data object Retried : FromKettuEvent()
    data object FileAccessReopened : FromKettuEvent()
    data class FileAccessAllowed(val label: String) : FromKettuEvent()
    data class WorkAsks(val ask: String, val label: String) : FromKettuEvent()
    data class DecisionAnswer(
        val decisionId: String,
        val answer: DecisionAnswerKind,
        val optionId: String? = null,
        val optionLabel: String? = null,
        val note: String? = null,
    ) : FromKettuEvent()

    data class DecisionUndo(
        val decisionId: String,
        val title: String? = null,
    ) : FromKettuEvent()

    data class InboxAnswer(
        val inboxId: String,
        val inboxKind: String,
        val title: String? = null,
        val label: String? = null,
        val note: String? = null,
    ) : FromKettuEvent()

    data class Other(val kind: String) : FromKettuEvent()

    /** True when this event renders as a full-width Kettu divider rather than a user bubble. */
    val isKettuDivider: Boolean
        get() = when (this) {
            Retried, FileAccessReopened, is FileAccessAllowed -> true
            is Resumed -> reason == "update" || reason == "restart" || reason == "crash"
            else -> false
        }

    companion object {
        fun fromJson(obj: JsonObject): FromKettuEvent? {
            val kind = obj.str("kind") ?: return null
            return when (kind) {
                "resumed" -> Resumed(
                    reason = obj.str("reason") ?: "restart",
                    waiting = obj.str("waiting"),
                    version = obj.str("version"),
                )
                "retried" -> Retried
                "file_access_reopened" -> FileAccessReopened
                "file_access_allowed" -> FileAccessAllowed(label = obj.str("label") ?: "")
                "work_asks" -> WorkAsks(
                    ask = obj.str("ask") ?: "",
                    label = obj.str("label") ?: "",
                )
                "decision_answer" -> DecisionAnswer(
                    decisionId = obj.str("decisionId") ?: "",
                    answer = DecisionAnswerKind.fromRaw(obj.str("answer")),
                    optionId = obj.str("optionId"),
                    optionLabel = obj.str("optionLabel"),
                    note = obj.str("note"),
                )
                "decision_undo" -> DecisionUndo(
                    decisionId = obj.str("decisionId") ?: "",
                    title = obj.str("title"),
                )
                "inbox_answer" -> InboxAnswer(
                    inboxId = obj.str("inboxId") ?: "",
                    inboxKind = obj.str("inboxKind") ?: "",
                    title = obj.str("title"),
                    label = obj.str("label"),
                    note = obj.str("note"),
                )
                else -> Other(kind = kind)
            }
        }
    }
}

/** User message entry including device, inter-session, channel, and Kettu system event metadata. */
@Serializable
data class UserEntry(
    val id: String,
    val content: List<UserContent>,
    val at: Double? = null,
    val steered: Boolean? = null,
    val from: FromSession? = null,
    val device: FromDevice? = null,
    val approval: Boolean? = null,
    val kettu: Boolean? = null,
    val attached: List<PluginAttached>? = null,
    val channel: FromChannel? = null,
    @Transient
    val kettuEvent: FromKettuEvent? = null,
) {
    companion object {
        /** Decodes a `user` thread entry, tolerating both `from: FromSession` and `from: { kind: "kettu", event }`. */
        fun fromJson(json: JsonObject): UserEntry {
            val id = json.str("id") ?: throw SerializationException("UserEntry missing id")
            val contentEl = json["content"] ?: JsonArray(emptyList())
            val content = ModelJson.decodeFromJsonElement<List<UserContent>>(contentEl)
            val fromObj = json["from"] as? JsonObject
            val fromSession = if (fromObj != null && fromObj.str("sessionId") != null) {
                runCatching { ModelJson.decodeFromJsonElement<FromSession>(fromObj) }.getOrNull()
            } else {
                null
            }
            val eventObj = (json["event"] as? JsonObject) ?: (fromObj?.get("event") as? JsonObject)
            val kettuEvent = eventObj?.let { FromKettuEvent.fromJson(it) }
            val device = json["device"]?.takeIf { it !is JsonNull }
                ?.let { runCatching { ModelJson.decodeFromJsonElement<FromDevice>(it) }.getOrNull() }
            val attached = json["attached"]?.takeIf { it !is JsonNull }
                ?.let { runCatching { ModelJson.decodeFromJsonElement<List<PluginAttached>>(it) }.getOrNull() }
            val channel = json["channel"]?.takeIf { it !is JsonNull }
                ?.let { runCatching { ModelJson.decodeFromJsonElement<FromChannel>(it) }.getOrNull() }
            val kettu = json.bool("kettu") ?: if (fromObj?.str("kind") == "kettu") true else null
            return UserEntry(
                id = id,
                content = content,
                at = json.double("at"),
                steered = json.bool("steered"),
                from = fromSession,
                device = device,
                approval = json.bool("approval"),
                kettu = kettu,
                attached = attached,
                channel = channel,
                kettuEvent = kettuEvent,
            )
        }
    }
}

/** Agent Markdown 回复条目。 */
@Serializable
data class AgentEntry(
    val id: String,
    val markdown: String,
    val attachments: List<ContentRef> = emptyList(),
    val streaming: Boolean = false,
    val at: Double? = null,
)

/** Agent 思考过程条目。 */
@Serializable
data class ThoughtEntry(
    val id: String,
    val markdown: String,
    val streaming: Boolean = false,
    val durationMs: Double? = null,
)

/** Digest placeholder for an oversized tool input (when `rawInput` is omitted). */
@Serializable
data class ToolInputDigest(
    @Serializable(with = FlexibleIntSerializer::class)
    val size: Int,
    @Serializable(with = FlexibleIntSerializer::class)
    val lines: Int,
)

/** Digest placeholder for an oversized tool output or diff. */
@Serializable
data class ContentDigest(
    val of: Of,
    @Serializable(with = FlexibleIntSerializer::class)
    val size: Int,
    @Serializable(with = FlexibleIntSerializer::class)
    val lines: Int? = null,
    val path: String? = null,
    @Serializable(with = FlexibleIntSerializer::class)
    val added: Int? = null,
    @Serializable(with = FlexibleIntSerializer::class)
    val removed: Int? = null,
) {
    @Serializable(with = ContentDigestOfSerializer::class)
    enum class Of(val rawValue: String) {
        MARKDOWN("markdown"),
        DIFF("diff"),
        OTHER("other");

        companion object {
            fun fromRaw(raw: String?): Of =
                entries.firstOrNull { it.rawValue == raw } ?: OTHER
        }
    }
}

/** `ContentDigest` 的领域别名。 */
typealias ToolContentDigest = ContentDigest

private object ContentDigestOfSerializer : KSerializer<ContentDigest.Of> {
    override val descriptor = PrimitiveSerialDescriptor("ContentDigestOf", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ContentDigest.Of) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ContentDigest.Of = ContentDigest.Of.fromRaw(decoder.decodeString())
}

/** Single localized hunk inside a multi-hunk [ToolContent.Diff]. */
@Serializable
data class DiffHunk(
    @Serializable(with = FlexibleIntSerializer::class)
    val oldStart: Int = 1,
    @Serializable(with = FlexibleIntSerializer::class)
    val newStart: Int = 1,
    val oldText: String = "",
    val newText: String = "",
    val atStart: Boolean? = null,
    val atEnd: Boolean? = null,
)

/** Tool content item: Markdown output, file diff (single or multi-hunk), rich reference, or digest. */
@Serializable(with = ToolContentSerializer::class)
sealed class ToolContent {
    /**
     * Markdown tool output block.
     * [trailingNewline] preserves whether streaming output ended with `\n` before fencing.
     */
    data class Markdown(
        val markdown: String,
        val trailingNewline: Boolean? = null,
    ) : ToolContent()

    data class Diff(
        val path: String,
        val oldText: String? = null,
        val newText: String,
        val oldStart: Int? = null,
        val newStart: Int? = null,
        val atStart: Boolean? = null,
        val atEnd: Boolean? = null,
        val hunks: List<DiffHunk>? = null,
        val oldLineCount: Int? = null,
        val newLineCount: Int? = null,
    ) : ToolContent() {
        /** Computes a combined [LineDiff] across all hunks (or single old/new pair when un-hunked). */
        fun computeLineDiff(context: Int = 3): LineDiff {
            val hunkList = hunks
            if (hunkList.isNullOrEmpty()) {
                val base = LineDiff.compute(oldText, newText, context = context)
                val oldOff = (oldStart ?: 1) - 1
                val newOff = (newStart ?: 1) - 1
                if (oldOff == 0 && newOff == 0) return base
                return LineDiff(
                    lines = base.lines.map { line ->
                        line.copy(
                            oldNumber = line.oldNumber?.let { it + oldOff },
                            newNumber = line.newNumber?.let { it + newOff },
                        )
                    },
                    hunks = base.hunks.map { h ->
                        h.copy(
                            oldStart = h.oldStart + oldOff,
                            newStart = h.newStart + newOff,
                        )
                    },
                    insertions = base.insertions,
                    deletions = base.deletions,
                )
            }

            val allLines = ArrayList<DiffLine>()
            val allHunks = ArrayList<LineDiff.Hunk>()
            var totalInsertions = 0
            var totalDeletions = 0

            for (hunk in hunkList) {
                val sub = LineDiff.compute(hunk.oldText, hunk.newText, context = context)
                val baseIdx = allLines.size
                val oldOff = (hunk.oldStart.coerceAtLeast(1)) - 1
                val newOff = (hunk.newStart.coerceAtLeast(1)) - 1
                sub.lines.forEach { line ->
                    allLines.add(
                        line.copy(
                            oldNumber = line.oldNumber?.let { it + oldOff },
                            newNumber = line.newNumber?.let { it + newOff },
                        ),
                    )
                }
                if (sub.hunks.isNotEmpty()) {
                    sub.hunks.forEach { sh ->
                        allHunks.add(
                            LineDiff.Hunk(
                                start = baseIdx + sh.start,
                                endExclusive = baseIdx + sh.endExclusive,
                                oldStart = sh.oldStart + oldOff,
                                oldCount = sh.oldCount,
                                newStart = sh.newStart + newOff,
                                newCount = sh.newCount,
                            ),
                        )
                    }
                } else if (sub.lines.isNotEmpty()) {
                    val oldCount = sub.lines.count { it.kind != DiffLine.Kind.ADDED }
                    val newCount = sub.lines.count { it.kind != DiffLine.Kind.REMOVED }
                    allHunks.add(
                        LineDiff.Hunk(
                            start = baseIdx,
                            endExclusive = allLines.size,
                            oldStart = hunk.oldStart.coerceAtLeast(1),
                            oldCount = oldCount,
                            newStart = hunk.newStart.coerceAtLeast(1),
                            newCount = newCount,
                        ),
                    )
                }
                totalInsertions += sub.insertions
                totalDeletions += sub.deletions
            }

            return LineDiff(
                lines = allLines,
                hunks = allHunks,
                insertions = totalInsertions,
                deletions = totalDeletions,
            )
        }
    }

    data class Ref(val ref: ContentRef) : ToolContent()
    data class Digest(val digest: ContentDigest) : ToolContent()
}

private object ToolContentSerializer : KSerializer<ToolContent> {
    override val descriptor = buildClassSerialDescriptor("ToolContent")

    override fun serialize(encoder: Encoder, value: ToolContent) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("ToolContent supports JSON only")
        val obj = when (value) {
            is ToolContent.Markdown -> buildJsonObject {
                put("type", "markdown")
                put("markdown", value.markdown)
                value.trailingNewline?.let { put("trailingNewline", it) }
            }
            is ToolContent.Diff -> buildJsonObject {
                put("type", "diff")
                put("path", value.path)
                if (value.oldText != null) put("oldText", value.oldText) else put("oldText", JsonNull)
                put("newText", value.newText)
                value.oldStart?.let { put("oldStart", it) }
                value.newStart?.let { put("newStart", it) }
                value.atStart?.let { put("atStart", it) }
                value.atEnd?.let { put("atEnd", it) }
                value.hunks?.let { put("hunks", ModelJson.encodeToJsonElement(it)) }
                value.oldLineCount?.let { put("oldLineCount", it) }
                value.newLineCount?.let { put("newLineCount", it) }
            }
            is ToolContent.Ref -> buildJsonObject {
                put("type", "ref")
                put("ref", ModelJson.encodeToJsonElement(value.ref))
            }
            is ToolContent.Digest -> {
                val base = ModelJson.encodeToJsonElement(value.digest) as JsonObject
                JsonObject(mapOf("type" to JsonPrimitive("digest")) + base)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): ToolContent {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("ToolContent supports JSON only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("ToolContent must be a JSON object")
        return when (obj.str("type")) {
            "diff" -> {
                val hunks = (obj["hunks"] as? JsonArray)?.mapNotNull { el ->
                    runCatching { ModelJson.decodeFromJsonElement<DiffHunk>(el) }.getOrNull()
                }?.takeIf { it.isNotEmpty() }
                ToolContent.Diff(
                    path = obj.str("path") ?: "",
                    oldText = obj.str("oldText"),
                    newText = obj.str("newText") ?: "",
                    oldStart = obj.int("oldStart"),
                    newStart = obj.int("newStart"),
                    atStart = obj.bool("atStart"),
                    atEnd = obj.bool("atEnd"),
                    hunks = hunks,
                    oldLineCount = obj.int("oldLineCount"),
                    newLineCount = obj.int("newLineCount"),
                )
            }
            "ref" -> {
                val refEl = obj["ref"] ?: throw SerializationException("ToolContent(ref) missing ref")
                ToolContent.Ref(ModelJson.decodeFromJsonElement<ContentRef>(refEl))
            }
            "digest" -> ToolContent.Digest(ModelJson.decodeFromJsonElement<ContentDigest>(obj))
            else -> ToolContent.Markdown(
                markdown = obj.str("markdown") ?: "",
                trailingNewline = obj.bool("trailingNewline"),
            )
        }
    }
}

/** 工具调用条目（涵盖普通工具调用、权限审批、多步提问、Plan 审批与 MCP 表单）。 */
@Serializable
data class ToolEntry(
    val id: String,
    val title: String,
    val toolKind: Kind = Kind.OTHER,
    val status: Status = Status.PENDING,
    val content: List<ToolContent> = emptyList(),
    val locations: List<Location> = emptyList(),
    val permission: PendingPermission? = null,
    val permissionResult: PermissionResult? = null,
    val rawInput: String? = null,
    val rawInputDigest: ToolInputDigest? = null,
    val description: String? = null,
    val label: String? = null,
    val question: String? = null,
    /** Why the question ended with no answer; null when it was answered or no reason is known. */
    @Serializable(with = NullableQuestionEndSerializer::class)
    val questionEnd: QuestionEnd? = null,
    val planVersion: Int? = null,
    val structured: JsonElement? = null,
    val elicitation: AskedElicitation? = null,
) {
    @Serializable(with = ToolKindSerializer::class)
    enum class Kind(val rawValue: String) {
        READ("read"),
        EDIT("edit"),
        DELETE("delete"),
        MOVE("move"),
        SEARCH("search"),
        EXECUTE("execute"),
        THINK("think"),
        FETCH("fetch"),
        SWITCH_MODE("switch_mode"),
        OTHER("other");

        companion object {
            fun fromRaw(raw: String?): Kind =
                entries.firstOrNull { it.rawValue == raw } ?: OTHER
        }
    }

    @Serializable(with = ToolStatusSerializer::class)
    enum class Status(val rawValue: String) {
        PENDING("pending"),
        IN_PROGRESS("in_progress"),
        COMPLETED("completed"),
        FAILED("failed"),
        CANCELLED("cancelled");

        companion object {
            fun fromRaw(raw: String?): Status =
                entries.firstOrNull { it.rawValue == raw } ?: PENDING
        }
    }

    @Serializable
    data class Location(
        val path: String,
        val line: Int? = null,
    )

    /** Why its question is over without an answer; null while it is open and once the user answered. */
    val unansweredEnd: QuestionEnd?
        get() = questionEnd.takeIf { permission == null && permissionResult !is PermissionResult.Answered }

    /** The first line of what it asked. */
    val questionLine: String
        get() = question?.lineSequence()?.map { it.trim() }?.firstOrNull { it.isNotEmpty() } ?: title

    /** 主机是否省略了该条目的超长输入或输出（需通过 `sessions.entry` 读取完整内容）。 */
    val isDigested: Boolean
        get() = (rawInput == null && rawInputDigest != null) || content.any { it is ToolContent.Digest }
}

private object ToolKindSerializer : KSerializer<ToolEntry.Kind> {
    override val descriptor = PrimitiveSerialDescriptor("ToolEntryKind", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ToolEntry.Kind) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ToolEntry.Kind = ToolEntry.Kind.fromRaw(decoder.decodeString())
}

private object ToolStatusSerializer : KSerializer<ToolEntry.Status> {
    override val descriptor = PrimitiveSerialDescriptor("ToolEntryStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ToolEntry.Status) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ToolEntry.Status = ToolEntry.Status.fromRaw(decoder.decodeString())
}

/** Why an agent's question ended before the user answered it. */
enum class QuestionEnd(val rawValue: String) {
    /** The user stopped it. */
    CANCELLED("cancelled"),

    /** The agent or Kettu stopped or restarted. */
    INTERRUPTED("interrupted"),

    /** A new message took its place. */
    REPLACED("replaced"),
    ;

    companion object {
        fun fromRaw(raw: String?): QuestionEnd? = entries.firstOrNull { it.rawValue == raw }
    }
}

/** A reason a newer host adds reads as none, so the entry still opens. */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
private object NullableQuestionEndSerializer : KSerializer<QuestionEnd?> {
    override val descriptor = PrimitiveSerialDescriptor("NullableQuestionEnd", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: QuestionEnd?) {
        if (value != null) encoder.encodeString(value.rawValue) else encoder.encodeNull()
    }

    override fun deserialize(decoder: Decoder): QuestionEnd? =
        ((decoder as? JsonDecoder)?.decodeJsonElement() as? JsonPrimitive)
            ?.takeIf { it.isString }
            ?.let { QuestionEnd.fromRaw(it.content) }
}

/** Three-tier permission risk level reported by the host. */
@Serializable(with = PermissionRiskSerializer::class)
enum class PermissionRisk(val rawValue: String) {
    SAFE("safe"),
    RISKY("risky"),
    DESTRUCTIVE("destructive");

    companion object {
        fun fromRaw(raw: String?): PermissionRisk? =
            entries.firstOrNull { it.rawValue == raw }
    }
}

private object PermissionRiskSerializer : KSerializer<PermissionRisk> {
    override val descriptor = PrimitiveSerialDescriptor("PermissionRisk", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: PermissionRisk) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): PermissionRisk =
        PermissionRisk.fromRaw(decoder.decodeString()) ?: PermissionRisk.RISKY
}

/** Decodes optional risk strings safely so unknown future values fall back to null instead of failing. */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
private object NullablePermissionRiskSerializer : KSerializer<PermissionRisk?> {
    override val descriptor = PrimitiveSerialDescriptor("NullablePermissionRisk", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: PermissionRisk?) {
        if (value != null) encoder.encodeString(value.rawValue) else encoder.encodeNull()
    }

    override fun deserialize(decoder: Decoder): PermissionRisk? {
        val jsonDecoder = decoder as? JsonDecoder
        if (jsonDecoder != null) {
            val element = jsonDecoder.decodeJsonElement()
            if (element is JsonNull) return null
            val raw = (element as? JsonPrimitive)?.takeIf { it.isString }?.content
            return PermissionRisk.fromRaw(raw)
        }
        return if (decoder.decodeNotNullMark()) {
            PermissionRisk.fromRaw(decoder.decodeString())
        } else {
            decoder.decodeNull()
        }
    }
}

/** Local heuristic for older hosts without a `risk` field: marks only Risky, never Destructive. */
fun isLocallyRiskyPermission(toolKind: ToolEntry.Kind): Boolean =
    toolKind == ToolEntry.Kind.EXECUTE || toolKind == ToolEntry.Kind.DELETE

/**
 * Resolves the display risk tier for a permission request.
 * Host `risk` wins over legacy `risky`; older hosts without either fall back to [isLocallyRiskyPermission].
 */
fun resolvePermissionRisk(
    permission: PendingPermission,
    toolKind: ToolEntry.Kind,
): PermissionRisk {
    permission.risk?.let { return it }
    val legacyRisky = permission.risky
    if (legacyRisky != null) {
        return if (legacyRisky) PermissionRisk.RISKY else PermissionRisk.SAFE
    }
    return if (isLocallyRiskyPermission(toolKind)) PermissionRisk.RISKY else PermissionRisk.SAFE
}

/**
 * Returns true when a permission is eligible for Inbox batch selection:
 * host `risk == safe`, or from an older host without `risk`, `risky` is not true and the local
 * check does not mark it Risky.
 */
fun isBatchSelectablePermission(
    permission: PendingPermission,
    toolKind: ToolEntry.Kind,
): Boolean {
    val hostRisk = permission.risk
    if (hostRisk != null) return hostRisk == PermissionRisk.SAFE
    return permission.risky != true && !isLocallyRiskyPermission(toolKind)
}

/** Pending permission, multi-step questions, plan approval, or MCP elicitation request. */
@Serializable
data class PendingPermission(
    val requestId: String,
    val options: List<Option> = emptyList(),
    val questions: List<PendingQuestion>? = null,
    val plan: Plan? = null,
    val elicitation: PendingElicitation? = null,
    val risky: Boolean? = null,
    @Serializable(with = NullablePermissionRiskSerializer::class)
    val risk: PermissionRisk? = null,
    val reason: String? = null,
) {
    @Serializable
    data class Option(
        val id: String,
        val name: String,
        val kind: PermissionKind,
        val description: String? = null,
        val preferred: Boolean? = null,
        val note: Boolean? = null,
    )

    @Serializable
    data class Plan(
        val markdown: String,
        val previous: String? = null,
    )
}

/** 多步提问中的单个问题。 */
@Serializable
data class PendingQuestion(
    val header: String,
    val question: String,
    val multiSelect: Boolean = false,
    val options: List<Choice> = emptyList(),
    val allowsText: Boolean = false,
    val secret: Boolean = false,
) {
    @Serializable
    data class Choice(
        val label: String,
        val description: String? = null,
    )
}

/** 提交给主机的单个问题答案。 */
@Serializable
data class QuestionAnswer(
    val question: Int,
    val choices: List<Int>,
    val text: String? = null,
)

/** 已回答的单个问题展示摘要（密文问题不留存 answer）。 */
@Serializable
data class AnsweredQuestion(
    val question: String,
    val answered: Boolean,
    val answer: String? = null,
)

/** 权限请求的最终结果：已回答、已取消或已撤回。 */
@Serializable(with = PermissionResultSerializer::class)
sealed class PermissionResult {
    data class Answered(
        val optionId: String,
        val kind: PermissionKind,
        val details: AnswerDetails? = null,
    ) : PermissionResult()

    data object Cancelled : PermissionResult()
    data object Withdrawn : PermissionResult()

    @Serializable
    data class AnswerDetails(
        val name: String? = null,
        val questions: List<AnsweredQuestion>? = null,
        val note: String? = null,
        val device: FromDevice? = null,
        val fields: List<AnsweredField>? = null,
    )
}

private object PermissionResultSerializer : KSerializer<PermissionResult> {
    override val descriptor = buildClassSerialDescriptor("PermissionResult")

    override fun serialize(encoder: Encoder, value: PermissionResult) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("PermissionResult 仅支持 JSON 编码")
        when (value) {
            PermissionResult.Cancelled -> jsonEncoder.encodeJsonElement(JsonPrimitive("cancelled"))
            PermissionResult.Withdrawn -> jsonEncoder.encodeJsonElement(JsonPrimitive("withdrawn"))
            is PermissionResult.Answered -> {
                val obj = buildJsonObject {
                    put("optionId", value.optionId)
                    put("kind", value.kind.rawValue)
                    value.details?.name?.let { put("name", it) }
                    value.details?.questions?.let { put("questions", ModelJson.encodeToJsonElement(it)) }
                    value.details?.note?.let { put("note", it) }
                    value.details?.device?.let { put("device", ModelJson.encodeToJsonElement(it)) }
                    value.details?.fields?.let { put("fields", ModelJson.encodeToJsonElement(it)) }
                }
                jsonEncoder.encodeJsonElement(obj)
            }
        }
    }

    override fun deserialize(decoder: Decoder): PermissionResult {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("PermissionResult 仅支持 JSON 解码")
        val element = jsonDecoder.decodeJsonElement()
        if (element is JsonPrimitive && element.isString) {
            return if (element.content == "withdrawn") PermissionResult.Withdrawn else PermissionResult.Cancelled
        }
        val obj = element as? JsonObject
            ?: throw SerializationException("PermissionResult 必须是字符串或对象")
        val optionId = obj.str("optionId") ?: throw SerializationException("PermissionResult 缺少 optionId")
        val kindStr = obj.str("kind") ?: throw SerializationException("PermissionResult 缺少 kind")
        val details = PermissionResult.AnswerDetails(
            name = obj.str("name"),
            questions = obj["questions"]?.takeIf { it !is JsonNull }
                ?.let { ModelJson.decodeFromJsonElement<List<AnsweredQuestion>>(it) },
            note = obj.str("note"),
            device = obj["device"]?.takeIf { it !is JsonNull }
                ?.let { ModelJson.decodeFromJsonElement<FromDevice>(it) },
            fields = obj["fields"]?.takeIf { it !is JsonNull }
                ?.let { ModelJson.decodeFromJsonElement<List<AnsweredField>>(it) },
        )
        val hasDetails = details.name != null || details.questions != null || details.note != null ||
            details.device != null || details.fields != null
        return PermissionResult.Answered(
            optionId = optionId,
            kind = PermissionKind.fromRaw(kindStr),
            details = if (hasDetails) details else null,
        )
    }
}

/** 子 Agent 或会话工具启动的子会话卡片条目。 */
@Serializable
data class SubagentEntry(
    val id: String,
    val sessionId: String,
    val kind: String? = null,
) {
    /** 是否为通过 session 工具发起的子会话（而非 Harness 内部子 Agent）。 */
    val startedSession: Boolean get() = kind == "session_started"
}

/** 对话中的计划列表条目。 */
@Serializable
data class PlanEntry(
    val id: String,
    val items: List<PlanItem> = emptyList(),
)

/** 系统提示/警告/错误横幅条目。 */
@Serializable
data class NoticeEntry(
    val id: String,
    val severity: Severity,
    val title: String,
    val description: String? = null,
    val cause: String? = null,
    val configWarning: JsonObject? = null,
) {
    @Serializable(with = NoticeSeveritySerializer::class)
    enum class Severity(val rawValue: String) {
        @SerialName("info") INFO("info"),
        @SerialName("warning") WARNING("warning"),
        @SerialName("error") ERROR("error");

        companion object {
            fun fromRaw(raw: String?): Severity = when (raw) {
                "warning" -> WARNING
                "error" -> ERROR
                else -> INFO
            }
        }
    }
}

private object NoticeSeveritySerializer : KSerializer<NoticeEntry.Severity> {
    override val descriptor = PrimitiveSerialDescriptor("NoticeSeverity", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: NoticeEntry.Severity) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): NoticeEntry.Severity = NoticeEntry.Severity.fromRaw(decoder.decodeString())
}

/** Context compaction timeline entry. */
@Serializable
data class CompactionEntry(
    val id: String,
    val status: String,
    val summary: String = "",
    /** What triggered compaction (`"idle"`, `"threshold"`, `"user"`, or null when omitted). */
    val trigger: String? = null,
)

/** Turn completion divider entry. */
@Serializable
data class TurnEndEntry(
    val id: String,
    val stopReason: StopReason,
    val durationMs: Double,
    /** Context tokens reported when this turn ended, used for prompt cache resend estimates. */
    @Serializable(with = FlexibleIntSerializer::class)
    val used: Int? = null,
)

/** 对话中的 Git 提交/推送/PR 卡片条目。 */
@Serializable
data class GitEntry(
    val id: String,
    val event: String,
    val commits: List<Commit>? = null,
    val more: Int? = null,
    val upstream: String? = null,
    val count: Int? = null,
    val branch: String? = null,
    val url: String? = null,
) {
    @Serializable
    data class Commit(
        val oid: String,
        val subject: String,
    )
}

/** 对话中的 Artifact 卡片条目。 */
@Serializable
data class ArtifactEntry(
    val id: String,
    val artifactId: String,
    val title: String,
    val action: String,
    val version: Int? = null,
    val writes: Int = 1,
)

/** Agent 请求访问移动设备权限的条目。 */
@Serializable
data class DeviceAccessEntry(
    val id: String,
    val deviceId: String,
    val deviceName: String,
    val decision: Answer? = null,
    val expiresAt: Double? = null,
    val revoked: Boolean? = null,
    val device: FromDevice? = null,
) {
    @Serializable
    enum class Choice(val rawValue: String) {
        @SerialName("session") SESSION("session"),
        @SerialName("always") ALWAYS("always"),
        @SerialName("deny") DENY("deny"),
    }

    @Serializable(with = DeviceAccessAnswerSerializer::class)
    enum class Answer(val rawValue: String) {
        @SerialName("session") SESSION("session"),
        @SerialName("always") ALWAYS("always"),
        @SerialName("deny") DENY("deny"),
        @SerialName("timeout") TIMEOUT("timeout");

        companion object {
            fun fromRaw(raw: String?): Answer = entries.firstOrNull { it.rawValue == raw } ?: DENY
        }
    }
}

private object DeviceAccessAnswerSerializer : KSerializer<DeviceAccessEntry.Answer> {
    override val descriptor = PrimitiveSerialDescriptor("DeviceAccessAnswer", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: DeviceAccessEntry.Answer) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): DeviceAccessEntry.Answer = DeviceAccessEntry.Answer.fromRaw(decoder.decodeString())
}

/** Project folder MCP servers or harness settings approval/notice entry. */
@Serializable
data class ProjectMcpEntry(
    val id: String,
    val servers: List<Server> = emptyList(),
    val items: List<DeclaredItem>? = null,
    val files: List<String>? = null,
    val selfRun: List<String>? = null,
    val notice: Boolean? = null,
    val decision: Answer? = null,
    val device: FromDevice? = null,
) {
    @Serializable
    data class Server(
        val name: String,
        val target: String,
    )

    @Serializable
    data class DeclaredItem(
        val kind: String,
        val target: String,
    )

    @Serializable
    enum class Choice(val rawValue: String) {
        @SerialName("use") USE("use"),
        @SerialName("all") ALL("all"),
        @SerialName("skip") SKIP("skip"),
    }

    @Serializable(with = ProjectMcpAnswerSerializer::class)
    enum class Answer(val rawValue: String) {
        @SerialName("use") USE("use"),
        @SerialName("all") ALL("all"),
        @SerialName("skip") SKIP("skip"),
        @SerialName("timeout") TIMEOUT("timeout");

        companion object {
            fun fromRaw(raw: String?): Answer = entries.firstOrNull { it.rawValue == raw } ?: SKIP
        }
    }
}

private object ProjectMcpAnswerSerializer : KSerializer<ProjectMcpEntry.Answer> {
    override val descriptor = PrimitiveSerialDescriptor("ProjectMcpAnswer", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ProjectMcpEntry.Answer) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ProjectMcpEntry.Answer = ProjectMcpEntry.Answer.fromRaw(decoder.decodeString())
}

/** 更换 Agent 接管对话的分隔线条目。 */
@Serializable
data class TakeoverEntry(
    val id: String,
    val agentId: String,
    val turns: Int,
    val omitted: Int? = null,
    val carried: String? = null,
    val summarize: Boolean? = null,
)

/** 主机端权限请求条目：浏览器访问新站点、控制桌面应用或电脑控制权限引导。 */
data class HostRequestEntry(
    val id: String,
    val subject: Subject,
    val answer: Answer? = null,
    val device: FromDevice? = null,
    val expiresAt: Double? = null,
    val steps: List<SetupStep> = emptyList(),
    val done: List<SetupStep> = emptyList(),
) {
    sealed class Subject {
        data class Site(val origin: String) : Subject()
        data class App(val name: String) : Subject()
        data object ComputerSetup : Subject()
    }

    enum class Answer(val rawValue: String) {
        SESSION("session"),
        PROJECT("project"),
        ALWAYS("always"),
        DENY("deny"),
        TIMEOUT("timeout"),
        READY("ready"),
        DECLINED("declined");

        companion object {
            fun fromRaw(raw: String?): Answer? = entries.firstOrNull { it.rawValue == raw }
        }
    }

    enum class SiteChoice(val rawValue: String) {
        SESSION("session"),
        PROJECT("project"),
        DENY("deny"),
    }

    enum class AppChoice(val rawValue: String) {
        SESSION("session"),
        ALWAYS("always"),
        DENY("deny"),
    }

    enum class SetupStep(val rawValue: String) {
        ENABLE("enable"),
        ACCESSIBILITY("accessibility"),
        SCREEN_RECORDING("screen-recording");

        companion object {
            fun fromRaw(raw: String?): SetupStep? = entries.firstOrNull { it.rawValue == raw }
        }
    }

    companion object {
        fun fromJson(kind: String, json: JsonObject): HostRequestEntry? {
            val id = json.str("id") ?: return null
            val subject = when (kind) {
                "browser_origin" -> {
                    val origin = json.str("origin") ?: return null
                    Subject.Site(origin)
                }
                "computer_app" -> {
                    val name = json.str("appName") ?: return null
                    Subject.App(name)
                }
                "computer_setup" -> Subject.ComputerSetup
                else -> return null
            }
            val rawAnswer = if (kind == "computer_setup") json.str("outcome") else json.str("decision")
            val answer = if (rawAnswer != null) {
                Answer.fromRaw(rawAnswer) ?: Answer.DENY
            } else {
                null
            }
            val device = json["device"]?.takeIf { it !is JsonNull }
                ?.let { runCatching { ModelJson.decodeFromJsonElement<FromDevice>(it) }.getOrNull() }
            val expiresAt = json.double("expiresAt")
            val steps = parseSteps(json["steps"])
            val done = parseSteps(json["done"])
            return HostRequestEntry(id, subject, answer, device, expiresAt, steps, done)
        }

        private fun parseSteps(element: JsonElement?): List<SetupStep> {
            val arr = element as? JsonArray ?: return emptyList()
            return arr.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
                .mapNotNull { SetupStep.fromRaw(it) }
        }
    }
}

// ============================================================================
// 其他对话请求卡片（对照 ThreadRequests.swift）
// ============================================================================

/** Agent 写入项目记忆或提议写入全局记忆的条目。 */
@Serializable
data class MemoryWriteEntry(
    val id: String,
    val layer: Layer,
    val action: Action,
    val memoryId: String? = null,
    val title: String,
    val status: Status,
    val undo: String? = null,
    val draft: Draft? = null,
    val device: FromDevice? = null,
) {
    @Serializable(with = MemoryWriteLayerSerializer::class)
    enum class Layer(val rawValue: String) {
        GLOBAL("global"),
        PROJECT("project"),
        BOT("bot");

        companion object {
            fun fromRaw(raw: String?): Layer =
                entries.firstOrNull { it.rawValue == raw } ?: PROJECT
        }
    }

    @Serializable(with = MemoryWriteActionSerializer::class)
    enum class Action(val rawValue: String) {
        @SerialName("remember") REMEMBER("remember"),
        @SerialName("update") UPDATE("update"),
        @SerialName("forget") FORGET("forget");

        companion object {
            fun fromRaw(raw: String?): Action = entries.firstOrNull { it.rawValue == raw } ?: REMEMBER
        }
    }

    @Serializable(with = MemoryWriteStatusSerializer::class)
    enum class Status(val rawValue: String) {
        @SerialName("written") WRITTEN("written"),
        @SerialName("undone") UNDONE("undone"),
        @SerialName("proposed") PROPOSED("proposed"),
        @SerialName("accepted") ACCEPTED("accepted"),
        @SerialName("declined") DECLINED("declined");

        companion object {
            fun fromRaw(raw: String?): Status = entries.firstOrNull { it.rawValue == raw } ?: WRITTEN
        }
    }

    @Serializable
    data class Draft(
        val title: String,
        val description: String,
        val body: String,
    )
}

private object MemoryWriteActionSerializer : KSerializer<MemoryWriteEntry.Action> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("MemoryWriteAction", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: MemoryWriteEntry.Action) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): MemoryWriteEntry.Action =
        MemoryWriteEntry.Action.fromRaw(decoder.decodeString())
}

private object MemoryWriteStatusSerializer : KSerializer<MemoryWriteEntry.Status> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("MemoryWriteStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: MemoryWriteEntry.Status) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): MemoryWriteEntry.Status =
        MemoryWriteEntry.Status.fromRaw(decoder.decodeString())
}

private object MemoryWriteLayerSerializer : KSerializer<MemoryWriteEntry.Layer> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("MemoryWriteLayer", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: MemoryWriteEntry.Layer) =
        encoder.encodeString(value.rawValue)

    override fun deserialize(decoder: Decoder): MemoryWriteEntry.Layer =
        MemoryWriteEntry.Layer.fromRaw(decoder.decodeString())
}

/** Interactive control surface kind. */
@Serializable(with = ControlSurfaceSerializer::class)
enum class ControlSurface(val rawValue: String) {
    @SerialName("browser") BROWSER("browser"),
    @SerialName("device") DEVICE("device"),
    @SerialName("terminal") TERMINAL("terminal"),
    @SerialName("computer") COMPUTER("computer");

    companion object {
        fun fromRaw(raw: String?): ControlSurface =
            entries.firstOrNull { it.rawValue == raw } ?: COMPUTER
    }
}

private object ControlSurfaceSerializer : KSerializer<ControlSurface> {
    override val descriptor = PrimitiveSerialDescriptor("ControlSurface", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ControlSurface) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ControlSurface = ControlSurface.fromRaw(decoder.decodeString())
}

/** Agent request asking the user to perform a human-only step (sign-in, verification code, etc.). */
@Serializable
data class ControlAskEntry(
    val id: String,
    val surface: ControlSurface,
    val step: Step,
    val target: String? = null,
    val reason: String = "",
    val outcome: Outcome? = null,
    val device: FromDevice? = null,
) {
    @Serializable(with = ControlAskStepSerializer::class)
    enum class Step(val rawValue: String) {
        @SerialName("sign_in") SIGN_IN("sign_in"),
        @SerialName("code") CODE("code"),
        @SerialName("check") CHECK("check"),
        @SerialName("other") OTHER("other");

        companion object {
            fun fromRaw(raw: String?): Step = entries.firstOrNull { it.rawValue == raw } ?: OTHER
        }
    }

    @Serializable(with = ControlAskOutcomeSerializer::class)
    enum class Outcome(val rawValue: String) {
        @SerialName("done") DONE("done"),
        @SerialName("skipped") SKIPPED("skipped"),
        @SerialName("ended") ENDED("ended");

        companion object {
            fun fromRaw(raw: String?): Outcome = entries.firstOrNull { it.rawValue == raw } ?: ENDED
        }
    }

    @Serializable
    enum class Answer(val rawValue: String) {
        @SerialName("done") DONE("done"),
        @SerialName("skipped") SKIPPED("skipped"),
    }
}

private object ControlAskStepSerializer : KSerializer<ControlAskEntry.Step> {
    override val descriptor = PrimitiveSerialDescriptor("ControlAskStep", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ControlAskEntry.Step) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ControlAskEntry.Step = ControlAskEntry.Step.fromRaw(decoder.decodeString())
}

private object ControlAskOutcomeSerializer : KSerializer<ControlAskEntry.Outcome> {
    override val descriptor = PrimitiveSerialDescriptor("ControlAskOutcome", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ControlAskEntry.Outcome) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ControlAskEntry.Outcome = ControlAskEntry.Outcome.fromRaw(decoder.decodeString())
}

/** Control-handoff and surface-usage note line inside a thread. */
@Serializable(with = ControlNoteEntrySerializer::class)
data class ControlNoteEntry(
    val id: String,
    val surface: ControlSurface,
    val event: Event,
) {
    sealed class Event {
        data class HandedBack(val durationMs: Double) : Event()
        data class Paused(val app: String) : Event()
        data class Used(val name: String) : Event()
        data class Other(val kind: String) : Event()
    }
}

private object ControlNoteEntrySerializer : KSerializer<ControlNoteEntry> {
    override val descriptor = buildClassSerialDescriptor("ControlNoteEntry")

    override fun serialize(encoder: Encoder, value: ControlNoteEntry) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("ControlNoteEntry supports JSON only")
        val obj = buildJsonObject {
            put("id", value.id)
            put("surface", value.surface.rawValue)
            when (val ev = value.event) {
                is ControlNoteEntry.Event.HandedBack -> {
                    put("event", "handed_back")
                    put("durationMs", ev.durationMs)
                }
                is ControlNoteEntry.Event.Paused -> {
                    put("event", "paused")
                    put("app", ev.app)
                }
                is ControlNoteEntry.Event.Used -> {
                    put("event", "used")
                    put("name", ev.name)
                }
                is ControlNoteEntry.Event.Other -> {
                    put("event", ev.kind)
                }
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): ControlNoteEntry {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("ControlNoteEntry supports JSON only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("ControlNoteEntry must be a JSON object")
        val id = obj.str("id") ?: throw SerializationException("ControlNoteEntry missing id")
        val surface = ControlSurface.fromRaw(obj.str("surface"))
        val eventKind = obj.str("event").orEmpty()
        val event = when (eventKind) {
            "handed_back" -> ControlNoteEntry.Event.HandedBack(obj.double("durationMs") ?: 0.0)
            "paused" -> ControlNoteEntry.Event.Paused(obj.str("app") ?: "")
            "used" -> ControlNoteEntry.Event.Used(obj.str("name") ?: "")
            else -> ControlNoteEntry.Event.Other(eventKind)
        }
        return ControlNoteEntry(id, surface, event)
    }
}

/** Project hooks approval entry. */
@Serializable
data class ProjectHooksEntry(
    val id: String,
    val hooks: List<Hook> = emptyList(),
    val decision: Answer? = null,
    val device: FromDevice? = null,
) {
    @Serializable
    data class Hook(
        val event: String,
        val target: String,
    )

    @Serializable
    enum class Choice(val rawValue: String) {
        @SerialName("use") USE("use"),
        @SerialName("all") ALL("all"),
        @SerialName("skip") SKIP("skip"),
    }

    @Serializable(with = ProjectHooksAnswerSerializer::class)
    enum class Answer(val rawValue: String) {
        @SerialName("use") USE("use"),
        @SerialName("all") ALL("all"),
        @SerialName("skip") SKIP("skip"),
        @SerialName("timeout") TIMEOUT("timeout");

        companion object {
            fun fromRaw(raw: String?): Answer = entries.firstOrNull { it.rawValue == raw } ?: SKIP
        }
    }
}

private object ProjectHooksAnswerSerializer : KSerializer<ProjectHooksEntry.Answer> {
    override val descriptor = PrimitiveSerialDescriptor("ProjectHooksAnswer", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ProjectHooksEntry.Answer) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ProjectHooksEntry.Answer = ProjectHooksEntry.Answer.fromRaw(decoder.decodeString())
}

/** Agent 起草的问题反馈卡片条目。 */
@Serializable(with = ProblemReportEntrySerializer::class)
data class ProblemReportEntry(
    val id: String,
    val title: String,
    val details: String,
    val error: String? = null,
    val outcome: Outcome? = null,
    val device: FromDevice? = null,
) {
    sealed class Outcome {
        data class Sent(val reportId: String) : Outcome()
        data object Saved : Outcome()
        data object Skipped : Outcome()

        fun toJson(): JsonObject = when (this) {
            is Sent -> jsonObj("kind" to "sent", "reportId" to reportId)
            Saved -> jsonObj("kind" to "saved")
            Skipped -> jsonObj("kind" to "skipped")
        }

        companion object {
            fun fromJson(element: JsonElement): Outcome {
                val obj = element as? JsonObject ?: throw SerializationException("ProblemReport.Outcome 必须是对象")
                return when (obj.str("kind")) {
                    "sent" -> Sent(obj.str("reportId") ?: "")
                    "saved" -> Saved
                    "skipped" -> Skipped
                    else -> Skipped
                }
            }
        }
    }
}

private object ProblemReportEntrySerializer : KSerializer<ProblemReportEntry> {
    override val descriptor = buildClassSerialDescriptor("ProblemReportEntry")

    override fun serialize(encoder: Encoder, value: ProblemReportEntry) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("ProblemReportEntry 仅支持 JSON 编码")
        val obj = buildJsonObject {
            put("id", value.id)
            put("title", value.title)
            put("details", value.details)
            value.error?.let { put("error", it) }
            value.outcome?.let { put("outcome", it.toJson()) }
            value.device?.let { put("device", ModelJson.encodeToJsonElement(it)) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): ProblemReportEntry {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("ProblemReportEntry 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("ProblemReportEntry 必须是 JSON 对象")
        val id = obj.str("id") ?: throw SerializationException("缺少 id")
        val title = obj.str("title") ?: throw SerializationException("缺少 title")
        val details = obj.str("details") ?: throw SerializationException("缺少 details")
        val error = obj.str("error")
        val outcome = obj["outcome"]?.takeIf { it !is JsonNull }?.let { ProblemReportEntry.Outcome.fromJson(it) }
        val device = obj["device"]?.takeIf { it !is JsonNull }
            ?.let { ModelJson.decodeFromJsonElement<FromDevice>(it) }
        return ProblemReportEntry(id, title, details, error, outcome, device)
    }
}

/** Agent request to publish, update, unlist, or delete a Marketplace listing. */
@Serializable(with = MarketPublishEntrySerializer::class)
data class MarketPublishEntry(
    val id: String,
    val action: Action,
    val item: Item,
    val listingId: String? = null,
    val version: String? = null,
    val previous: String? = null,
    val installs: Int = 0,
    val visibility: Visibility = Visibility.EVERYONE,
    val notes: String? = null,
    val adds: List<Adds> = emptyList(),
    val runs: List<String> = emptyList(),
    val manifest: String? = null,
    val folder: String = "",
    val files: List<File> = emptyList(),
    val bytes: Int = 0,
    val changes: List<Change>? = null,
    val suggestedPublisher: String? = null,
    val workflow: JsonObject? = null,
    val plugin: PluginInfo? = null,
    val converted: JsonObject? = null,
    val fromTask: FromTask? = null,
    val expiresAt: Double? = null,
    val outcome: Outcome? = null,
    val device: FromDevice? = null,
) {
    @Serializable(with = MarketPublishActionSerializer::class)
    enum class Action(val rawValue: String) {
        @SerialName("publish") PUBLISH("publish"),
        @SerialName("unlist") UNLIST("unlist"),
        @SerialName("delete") DELETE("delete");

        companion object {
            fun fromRaw(raw: String?): Action = when (raw) {
                "unlist" -> UNLIST
                "delete" -> DELETE
                else -> PUBLISH
            }
        }
    }

    @Serializable(with = MarketPublishVisibilitySerializer::class)
    enum class Visibility(val rawValue: String) {
        @SerialName("public") EVERYONE("public"),
        @SerialName("private") ONLY_ME("private"),
        @SerialName("unlisted") UNLISTED("unlisted");

        companion object {
            fun fromRaw(raw: String?): Visibility = entries.firstOrNull { it.rawValue == raw } ?: EVERYONE
        }
    }

    @Serializable
    data class Item(
        val name: String,
        val slug: String = "",
        /** `skill`, `workflow`, `plugin`, `agent-plugin`, or `mcp-server`. */
        val kind: String = "",
        val harness: String? = null,
        val description: String = "",
    )

    @Serializable
    data class Adds(
        val label: String,
        val items: List<String> = emptyList(),
    )

    @Serializable
    data class File(
        val path: String,
        val size: Int = 0,
    )

    @Serializable
    data class Change(
        /** `added`, `changed`, or `removed`. */
        val status: String,
        val path: String,
        val added: Int? = null,
        val removed: Int? = null,
    )

    @Serializable
    data class Problem(
        val path: String? = null,
        val message: String,
    )

    @Serializable
    data class Finding(
        val severity: String = "warning",
        val rule: String = "",
        val path: String? = null,
        val message: String = "",
    )

    @Serializable
    data class PluginScript(
        val entry: String,
        val api: Int = 1,
    )

    @Serializable
    data class PluginInfo(
        val script: PluginScript? = null,
        val permissions: List<String> = emptyList(),
        val notes: List<String> = emptyList(),
    )

    @Serializable
    data class FromTask(
        val taskId: String,
        val title: String = "",
        val sameFlow: Boolean = false,
        val changes: String? = null,
        val before: String = "",
        val after: String = "",
    )

    sealed class Outcome {
        data object Publishing : Outcome()
        data object Unlisting : Outcome()
        data object Deleting : Outcome()
        data class Published(
            val handle: String,
            val version: String,
            val listingId: String? = null,
        ) : Outcome()
        data class Held(
            val handle: String,
            val version: String,
            val listingId: String? = null,
            val holdReason: String? = null,
            val findings: List<Finding> = emptyList(),
        ) : Outcome()
        data object Unlisted : Outcome()
        data object Deleted : Outcome()
        data class Failed(val message: String, val problems: List<Problem> = emptyList()) : Outcome()
        data object Later : Outcome()
        data object Expired : Outcome()
        data object Ended : Outcome()
        data object Interrupted : Outcome()
        data class Other(val kind: String) : Outcome()
    }

    enum class Decision(val rawValue: String) {
        CONFIRM("confirm"),
        LATER("later"),
    }

    val isNewListing: Boolean get() = action == Action.PUBLISH && listingId == null
    val isNewVersion: Boolean get() = action == Action.PUBLISH && listingId != null
}

private object MarketPublishActionSerializer : KSerializer<MarketPublishEntry.Action> {
    override val descriptor = PrimitiveSerialDescriptor("MarketPublishAction", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: MarketPublishEntry.Action) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): MarketPublishEntry.Action =
        MarketPublishEntry.Action.fromRaw(decoder.decodeString())
}

private object MarketPublishVisibilitySerializer : KSerializer<MarketPublishEntry.Visibility> {
    override val descriptor = PrimitiveSerialDescriptor("MarketPublishVisibility", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: MarketPublishEntry.Visibility) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): MarketPublishEntry.Visibility =
        MarketPublishEntry.Visibility.fromRaw(decoder.decodeString())
}

private object MarketPublishEntrySerializer : KSerializer<MarketPublishEntry> {
    override val descriptor = buildClassSerialDescriptor("MarketPublishEntry")

    override fun serialize(encoder: Encoder, value: MarketPublishEntry) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("MarketPublishEntry supports JSON only")
        val obj = buildJsonObject {
            put("id", value.id)
            put("action", value.action.rawValue)
            put("item", ModelJson.encodeToJsonElement(value.item))
            value.listingId?.let { put("listingId", it) }
            value.version?.let { put("version", it) }
            value.previous?.let { put("previous", it) }
            put("installs", value.installs)
            put("visibility", value.visibility.rawValue)
            value.notes?.let { put("notes", it) }
            put("adds", ModelJson.encodeToJsonElement(value.adds))
            put("runs", ModelJson.encodeToJsonElement(value.runs))
            value.manifest?.let { put("manifest", it) }
            put("folder", value.folder)
            put("files", ModelJson.encodeToJsonElement(value.files))
            put("bytes", value.bytes)
            value.changes?.let { put("changes", ModelJson.encodeToJsonElement(it)) }
            value.suggestedPublisher?.let { put("publisher", buildJsonObject { put("suggested", it) }) }
            value.workflow?.let { put("workflow", it) }
            value.plugin?.let { put("plugin", ModelJson.encodeToJsonElement(it)) }
            value.converted?.let { put("converted", it) }
            value.fromTask?.let { put("fromTask", ModelJson.encodeToJsonElement(it)) }
            value.expiresAt?.let { put("expiresAt", it) }
            value.outcome?.let { put("outcome", encodeOutcome(it)) }
            value.device?.let { put("device", ModelJson.encodeToJsonElement(it)) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    private fun encodeOutcome(outcome: MarketPublishEntry.Outcome): JsonObject = when (outcome) {
        MarketPublishEntry.Outcome.Publishing -> jsonObj("kind" to "publishing")
        MarketPublishEntry.Outcome.Unlisting -> jsonObj("kind" to "unlisting")
        MarketPublishEntry.Outcome.Deleting -> jsonObj("kind" to "deleting")
        is MarketPublishEntry.Outcome.Published -> buildJsonObject {
            put("kind", "published")
            outcome.listingId?.let { put("listingId", it) }
            put("handle", outcome.handle)
            put("version", outcome.version)
        }
        is MarketPublishEntry.Outcome.Held -> buildJsonObject {
            put("kind", "published")
            outcome.listingId?.let { put("listingId", it) }
            put("handle", outcome.handle)
            put("version", outcome.version)
            put("held", true)
            outcome.holdReason?.let { put("holdReason", it) }
            if (outcome.findings.isNotEmpty()) {
                put("findings", ModelJson.encodeToJsonElement(outcome.findings))
            }
        }
        MarketPublishEntry.Outcome.Unlisted -> jsonObj("kind" to "unlisted")
        MarketPublishEntry.Outcome.Deleted -> jsonObj("kind" to "deleted")
        is MarketPublishEntry.Outcome.Failed -> buildJsonObject {
            put("kind", "failed")
            put("message", outcome.message)
            put("problems", ModelJson.encodeToJsonElement(outcome.problems))
        }
        MarketPublishEntry.Outcome.Later -> jsonObj("kind" to "later")
        MarketPublishEntry.Outcome.Expired -> jsonObj("kind" to "expired")
        MarketPublishEntry.Outcome.Ended -> jsonObj("kind" to "ended")
        MarketPublishEntry.Outcome.Interrupted -> jsonObj("kind" to "interrupted")
        is MarketPublishEntry.Outcome.Other -> jsonObj("kind" to outcome.kind)
    }

    override fun deserialize(decoder: Decoder): MarketPublishEntry {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("MarketPublishEntry supports JSON only")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("MarketPublishEntry must be a JSON object")
        val id = obj.str("id") ?: throw SerializationException("MarketPublishEntry missing id")
        val action = MarketPublishEntry.Action.fromRaw(obj.str("action"))
        val item = obj["item"]?.let {
            runCatching { ModelJson.decodeFromJsonElement<MarketPublishEntry.Item>(it) }.getOrNull()
        } ?: throw SerializationException("MarketPublishEntry missing item")
        val visibility = MarketPublishEntry.Visibility.fromRaw(obj.str("visibility"))
        val folder = obj.str("folder") ?: ""
        val installs = (obj["installs"] as? JsonPrimitive)?.content?.toIntOrNull() ?: 0
        val adds = obj["adds"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<List<MarketPublishEntry.Adds>>(it) }.getOrNull() }
            ?: emptyList()
        val runs = obj["runs"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<List<String>>(it) }.getOrNull() }
            ?: emptyList()
        val files = obj["files"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<List<MarketPublishEntry.File>>(it) }.getOrNull() }
            ?: emptyList()
        val bytes = (obj["bytes"] as? JsonPrimitive)?.content?.toIntOrNull() ?: 0
        val changes = obj["changes"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<List<MarketPublishEntry.Change>>(it) }.getOrNull() }
        val suggestedPublisher = (obj["publisher"] as? JsonObject)?.str("suggested")
        val workflow = obj["workflow"] as? JsonObject
        val plugin = obj["plugin"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<MarketPublishEntry.PluginInfo>(it) }.getOrNull() }
        val converted = obj["converted"] as? JsonObject
        val fromTask = obj["fromTask"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<MarketPublishEntry.FromTask>(it) }.getOrNull() }
        val expiresAt = obj.double("expiresAt")
        val outcome = obj["outcome"]?.takeIf { it !is JsonNull }?.let { decodeOutcome(it) }
        val device = obj["device"]?.takeIf { it !is JsonNull }
            ?.let { runCatching { ModelJson.decodeFromJsonElement<FromDevice>(it) }.getOrNull() }
        return MarketPublishEntry(
            id = id,
            action = action,
            item = item,
            listingId = obj.str("listingId"),
            version = obj.str("version"),
            previous = obj.str("previous"),
            installs = installs,
            visibility = visibility,
            notes = obj.str("notes"),
            adds = adds,
            runs = runs,
            manifest = obj.str("manifest"),
            folder = folder,
            files = files,
            bytes = bytes,
            changes = changes,
            suggestedPublisher = suggestedPublisher,
            workflow = workflow,
            plugin = plugin,
            converted = converted,
            fromTask = fromTask,
            expiresAt = expiresAt,
            outcome = outcome,
            device = device,
        )
    }

    private fun decodeOutcome(element: JsonElement): MarketPublishEntry.Outcome {
        val obj = element as? JsonObject ?: return MarketPublishEntry.Outcome.Other(element.toString())
        val kind = obj.str("kind").orEmpty()
        return when (kind) {
            "publishing" -> MarketPublishEntry.Outcome.Publishing
            "unlisting" -> MarketPublishEntry.Outcome.Unlisting
            "deleting" -> MarketPublishEntry.Outcome.Deleting
            "published" -> {
                val handle = obj.str("handle") ?: ""
                val version = obj.str("version") ?: ""
                val listingId = obj.str("listingId")
                if (obj.bool("held") == true) {
                    val findings = (obj["findings"] as? JsonArray)?.mapNotNull { el ->
                        when (el) {
                            is JsonObject -> MarketPublishEntry.Finding(
                                severity = el.str("severity") ?: "warning",
                                rule = el.str("rule") ?: el.str("code") ?: "",
                                path = el.str("path"),
                                message = el.str("message") ?: el.str("text") ?: "",
                            )
                            is JsonPrimitive -> el.takeIf { it.isString }?.content?.takeIf { it.isNotBlank() }?.let { msg ->
                                MarketPublishEntry.Finding(severity = "warning", rule = "", message = msg)
                            }
                            else -> null
                        }
                    }.orEmpty()
                    MarketPublishEntry.Outcome.Held(
                        handle = handle,
                        version = version,
                        listingId = listingId,
                        holdReason = obj.str("holdReason"),
                        findings = findings,
                    )
                } else {
                    MarketPublishEntry.Outcome.Published(
                        handle = handle,
                        version = version,
                        listingId = listingId,
                    )
                }
            }
            "unlisted" -> MarketPublishEntry.Outcome.Unlisted
            "deleted" -> MarketPublishEntry.Outcome.Deleted
            "failed" -> {
                val problems = (obj["problems"] as? JsonArray)?.mapNotNull { el ->
                    val po = el as? JsonObject ?: return@mapNotNull null
                    val msg = po.str("message") ?: po.str("text") ?: return@mapNotNull null
                    MarketPublishEntry.Problem(path = po.str("path"), message = msg)
                }.orEmpty()
                MarketPublishEntry.Outcome.Failed(obj.str("message") ?: "", problems)
            }
            "later" -> MarketPublishEntry.Outcome.Later
            "expired" -> MarketPublishEntry.Outcome.Expired
            "ended" -> MarketPublishEntry.Outcome.Ended
            "interrupted" -> MarketPublishEntry.Outcome.Interrupted
            else -> MarketPublishEntry.Outcome.Other(kind)
        }
    }
}

// ============================================================================
// MCP 服务器表单 / 外链请求（Elicitation）
// ============================================================================

/** MCP 服务器通过 Agent 发起的表单或外链授权请求。 */
@Serializable(with = PendingElicitationSerializer::class)
sealed class PendingElicitation {
    data class Form(val server: String, val message: String, val fields: List<FormField>) : PendingElicitation()
    data class Url(val server: String, val message: String, val url: String) : PendingElicitation()
    data object Other : PendingElicitation()
}

private object PendingElicitationSerializer : KSerializer<PendingElicitation> {
    override val descriptor = buildClassSerialDescriptor("PendingElicitation")

    override fun serialize(encoder: Encoder, value: PendingElicitation) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("PendingElicitation 仅支持 JSON 编码")
        val obj = when (value) {
            is PendingElicitation.Form -> buildJsonObject {
                put("kind", "form")
                put("server", value.server)
                put("message", value.message)
                put("fields", ModelJson.encodeToJsonElement(value.fields))
            }
            is PendingElicitation.Url -> buildJsonObject {
                put("kind", "url")
                put("server", value.server)
                put("message", value.message)
                put("url", value.url)
            }
            PendingElicitation.Other -> buildJsonObject { put("kind", "other") }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): PendingElicitation {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("PendingElicitation 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("PendingElicitation 必须是 JSON 对象")
        return when (obj.str("kind")) {
            "form" -> PendingElicitation.Form(
                server = obj.str("server") ?: throw SerializationException("缺少 server"),
                message = obj.str("message") ?: "",
                fields = ModelJson.decodeFromJsonElement<List<FormField>>(
                    obj["fields"] ?: throw SerializationException("缺少 fields"),
                ),
            )
            "url" -> PendingElicitation.Url(
                server = obj.str("server") ?: throw SerializationException("缺少 server"),
                message = obj.str("message") ?: "",
                url = obj.str("url") ?: throw SerializationException("缺少 url"),
            )
            else -> PendingElicitation.Other
        }
    }
}

/** 已回答的 MCP 表单/外链请求摘要（不含表单字段结构）。 */
@Serializable
data class AskedElicitation(
    val server: String,
    /** `form` 或 `url`。 */
    val kind: String,
    val url: String? = null,
)

/** 表单选项。 */
@Serializable
data class FormChoice(
    val value: String,
    val label: String,
)

/** MCP 表单的单个字段（基于 JSON Schema 属性生成）。 */
@Serializable(with = FormFieldSerializer::class)
data class FormField(
    val key: String,
    val title: String,
    val description: String? = null,
    val required: Boolean = false,
    val kind: Kind,
) {
    sealed class Kind {
        data class Text(
            val format: String? = null,
            val minLength: Int? = null,
            val maxLength: Int? = null,
            val default: String? = null,
        ) : Kind()

        data class Number(
            val integer: Boolean = false,
            val minimum: Double? = null,
            val maximum: Double? = null,
            val default: Double? = null,
        ) : Kind()

        data class BooleanField(val default: Boolean? = null) : Kind()

        data class Choice(
            val choices: List<FormChoice>,
            val default: String? = null,
        ) : Kind()

        data class Choices(
            val choices: List<FormChoice>,
            val minItems: Int? = null,
            val maxItems: Int? = null,
            val default: List<String>? = null,
        ) : Kind()

        data class Unsupported(val type: String) : Kind()
    }
}

private object FormFieldSerializer : KSerializer<FormField> {
    override val descriptor = buildClassSerialDescriptor("FormField")

    override fun serialize(encoder: Encoder, value: FormField) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("FormField 仅支持 JSON 编码")
        val obj = buildJsonObject {
            put("key", value.key)
            put("title", value.title)
            value.description?.let { put("description", it) }
            put("required", value.required)
            when (val k = value.kind) {
                is FormField.Kind.Text -> {
                    put("type", "text")
                    k.format?.let { put("format", it) }
                    k.minLength?.let { put("minLength", it) }
                    k.maxLength?.let { put("maxLength", it) }
                    k.default?.let { put("default", it) }
                }
                is FormField.Kind.Number -> {
                    put("type", "number")
                    put("integer", k.integer)
                    k.minimum?.let { put("minimum", it) }
                    k.maximum?.let { put("maximum", it) }
                    k.default?.let { put("default", it) }
                }
                is FormField.Kind.BooleanField -> {
                    put("type", "boolean")
                    k.default?.let { put("default", it) }
                }
                is FormField.Kind.Choice -> {
                    put("type", "choice")
                    put("choices", ModelJson.encodeToJsonElement(k.choices))
                    k.default?.let { put("default", it) }
                }
                is FormField.Kind.Choices -> {
                    put("type", "choices")
                    put("choices", ModelJson.encodeToJsonElement(k.choices))
                    k.minItems?.let { put("minItems", it) }
                    k.maxItems?.let { put("maxItems", it) }
                    k.default?.let { put("default", ModelJson.encodeToJsonElement(it)) }
                }
                is FormField.Kind.Unsupported -> put("type", k.type)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): FormField {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("FormField 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("FormField 必须是 JSON 对象")
        val key = obj.str("key") ?: throw SerializationException("FormField 缺少 key")
        val title = obj.str("title") ?: key
        val description = obj.str("description")
        val required = obj.bool("required") ?: false
        val type = obj.str("type") ?: throw SerializationException("FormField 缺少 type")
        val kind = when (type) {
            "text" -> FormField.Kind.Text(
                format = obj.str("format"),
                minLength = (obj["minLength"] as? JsonPrimitive)?.content?.toIntOrNull(),
                maxLength = (obj["maxLength"] as? JsonPrimitive)?.content?.toIntOrNull(),
                default = obj.str("default"),
            )
            "number" -> FormField.Kind.Number(
                integer = obj.bool("integer") ?: false,
                minimum = obj.double("minimum"),
                maximum = obj.double("maximum"),
                default = obj.double("default"),
            )
            "boolean" -> FormField.Kind.BooleanField(default = obj.bool("default"))
            "choice" -> FormField.Kind.Choice(
                choices = ModelJson.decodeFromJsonElement<List<FormChoice>>(
                    obj["choices"] ?: throw SerializationException("choice 缺少 choices"),
                ),
                default = obj.str("default"),
            )
            "choices" -> FormField.Kind.Choices(
                choices = ModelJson.decodeFromJsonElement<List<FormChoice>>(
                    obj["choices"] ?: throw SerializationException("choices 缺少 choices"),
                ),
                minItems = (obj["minItems"] as? JsonPrimitive)?.content?.toIntOrNull(),
                maxItems = (obj["maxItems"] as? JsonPrimitive)?.content?.toIntOrNull(),
                default = obj["default"]?.takeIf { it !is JsonNull }
                    ?.let { ModelJson.decodeFromJsonElement<List<String>>(it) },
            )
            else -> FormField.Kind.Unsupported(type)
        }
        return FormField(key, title, description, required, kind)
    }
}

/** 表单提交的单个字段值。 */
sealed class FormValue {
    data class Text(val text: String) : FormValue()
    data class Number(val number: Double) : FormValue()
    data class Bool(val value: Boolean) : FormValue()
    data class ListValue(val items: List<String>) : FormValue()

    fun toJsonElement(): JsonElement = when (this) {
        is Text -> JsonPrimitive(text)
        is Number -> if (round(number) == number && abs(number) < 9e15) {
            JsonPrimitive(number.toLong())
        } else {
            JsonPrimitive(number)
        }
        is Bool -> JsonPrimitive(value)
        is ListValue -> JsonArray(items.map { JsonPrimitive(it) })
    }
}

/** 已提交表单的字段展示摘要。 */
@Serializable
data class AnsweredField(
    val title: String,
    val value: String,
)

/** 问题反馈附带的来源上下文。 */
@Serializable
data class ReportContext(
    val sessionId: String? = null,
    val agentId: String? = null,
    val error: String? = null,
) {
    fun toJson(): JsonObject = jsonObjNullable(
        "sessionId" to sessionId,
        "agentId" to agentId,
        "error" to error,
    )
}

/** Agent 通过设置工具发起修改 Kettu 设置的卡片或回执条目。 */
@Serializable(with = SettingsChangeEntrySerializer::class)
data class SettingsChangeEntry(
    val id: String,
    val items: List<Item>,
    val asked: Boolean,
    val expiresAt: Double? = null,
    val outcome: Outcome? = null,
    val device: FromDevice? = null,
) {
    @Serializable
    data class Item(
        val id: String,
        val place: String,
        val name: String,
        val from: Value,
        val to: Value,
        val warning: String? = null,
        val section: String,
        val item: String? = null,
        val row: String,
    ) {
        @Serializable
        data class Value(
            val value: JsonElement,
            val text: String,
        )
    }

    sealed class Outcome {
        data class Changed(val undone: Boolean, val stale: Boolean) : Outcome()
        data object Declined : Outcome()
        data object Expired : Outcome()
        data object Ended : Outcome()
        data class Failed(val message: String) : Outcome()
    }

    enum class Decision(val rawValue: String) {
        CHANGE("change"),
        KEEP("keep"),
    }
}

private object SettingsChangeEntrySerializer : KSerializer<SettingsChangeEntry> {
    override val descriptor = buildClassSerialDescriptor("SettingsChangeEntry")

    override fun serialize(encoder: Encoder, value: SettingsChangeEntry) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("SettingsChangeEntry 仅支持 JSON 编码")
        val obj = buildJsonObject {
            put("id", value.id)
            put("items", ModelJson.encodeToJsonElement(value.items))
            put("asked", value.asked)
            value.expiresAt?.let { put("expiresAt", it) }
            value.outcome?.let { out ->
                val outObj = when (out) {
                    is SettingsChangeEntry.Outcome.Changed -> jsonObj(
                        "kind" to "changed", "undone" to out.undone, "stale" to out.stale,
                    )
                    SettingsChangeEntry.Outcome.Declined -> jsonObj("kind" to "declined")
                    SettingsChangeEntry.Outcome.Expired -> jsonObj("kind" to "expired")
                    SettingsChangeEntry.Outcome.Ended -> jsonObj("kind" to "ended")
                    is SettingsChangeEntry.Outcome.Failed -> jsonObj("kind" to "failed", "message" to out.message)
                }
                put("outcome", outObj)
            }
            value.device?.let { put("device", ModelJson.encodeToJsonElement(it)) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): SettingsChangeEntry {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("SettingsChangeEntry 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("SettingsChangeEntry 必须是 JSON 对象")
        val id = obj.str("id") ?: throw SerializationException("缺少 id")
        val items = ModelJson.decodeFromJsonElement<List<SettingsChangeEntry.Item>>(
            obj["items"] ?: throw SerializationException("缺少 items"),
        )
        val asked = obj.bool("asked") ?: throw SerializationException("缺少 asked")
        val expiresAt = obj.double("expiresAt")
        val device = obj["device"]?.takeIf { it !is JsonNull }
            ?.let { ModelJson.decodeFromJsonElement<FromDevice>(it) }
        val outcome = obj["outcome"]?.takeIf { it !is JsonNull }?.let { raw ->
            val outObj = raw as? JsonObject ?: throw SerializationException("outcome 必须是对象")
            when (outObj.str("kind")) {
                "changed" -> SettingsChangeEntry.Outcome.Changed(
                    undone = outObj.bool("undone") == true,
                    stale = outObj.bool("stale") == true,
                )
                "declined" -> SettingsChangeEntry.Outcome.Declined
                "expired" -> SettingsChangeEntry.Outcome.Expired
                "ended" -> SettingsChangeEntry.Outcome.Ended
                "failed" -> SettingsChangeEntry.Outcome.Failed(outObj.str("message") ?: "")
                else -> SettingsChangeEntry.Outcome.Ended
            }
        }
        return SettingsChangeEntry(id, items, asked, expiresAt, outcome, device)
    }
}

/** Agent request asking to access a user-opened terminal, browser tab, browser profile, or file upload. */
@Serializable
data class SurfaceAccessEntry(
    val id: String,
    val surface: Surface,
    val targetId: String,
    val targetName: String,
    val readOnly: Boolean? = null,
    val passwords: Boolean? = null,
    val rename: String? = null,
    val browserTarget: Boolean? = null,
    val browserUpload: BrowserUpload? = null,
    val decision: Answer? = null,
    val expiresAt: Double? = null,
    val revoked: Boolean? = null,
    val device: FromDevice? = null,
) {
    @Serializable
    data class UploadFile(
        val path: String,
        val name: String = "",
        @Serializable(with = FlexibleLongSerializer::class)
        val size: Long = 0L,
    ) {
        val displayName: String
            get() = name.takeIf { it.isNotBlank() }
                ?: path.substringAfterLast('/').substringAfterLast('\\').ifBlank { path }
    }

    @Serializable
    data class BrowserUpload(
        val url: String,
        val files: List<UploadFile> = emptyList(),
    )

    @Serializable(with = SurfaceAccessSurfaceSerializer::class)
    enum class Surface(val rawValue: String) {
        @SerialName("terminal") TERMINAL("terminal"),
        @SerialName("browser") BROWSER("browser");

        companion object {
            fun fromRaw(raw: String?): Surface = if (raw == "browser") BROWSER else TERMINAL
        }
    }

    @Serializable
    enum class Choice(val rawValue: String) {
        @SerialName("allow") ALLOW("allow"),
        @SerialName("deny") DENY("deny"),
    }

    @Serializable(with = SurfaceAccessAnswerSerializer::class)
    enum class Answer(val rawValue: String) {
        @SerialName("allow") ALLOW("allow"),
        @SerialName("deny") DENY("deny"),
        @SerialName("timeout") TIMEOUT("timeout");

        companion object {
            fun fromRaw(raw: String?): Answer = entries.firstOrNull { it.rawValue == raw } ?: DENY
        }
    }
}

private object SurfaceAccessSurfaceSerializer : KSerializer<SurfaceAccessEntry.Surface> {
    override val descriptor = PrimitiveSerialDescriptor("SurfaceAccessSurface", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SurfaceAccessEntry.Surface) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SurfaceAccessEntry.Surface =
        SurfaceAccessEntry.Surface.fromRaw(decoder.decodeString())
}

private object SurfaceAccessAnswerSerializer : KSerializer<SurfaceAccessEntry.Answer> {
    override val descriptor = PrimitiveSerialDescriptor("SurfaceAccessAnswer", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: SurfaceAccessEntry.Answer) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): SurfaceAccessEntry.Answer =
        SurfaceAccessEntry.Answer.fromRaw(decoder.decodeString())
}

// ============================================================================
// Visual Decision Cards (matching `src/shared/decision.ts` & iOS `DecisionTypes.swift`)
// ============================================================================

/** How visual previews inside a decision card can be compared. */
@Serializable(with = DecisionCompareModeSerializer::class)
enum class DecisionCompareMode(val rawValue: String) {
    SWIPE("swipe"),
    SIDE("side"),
    FLIP("flip");

    companion object {
        fun fromRaw(raw: String?): DecisionCompareMode =
            entries.firstOrNull { it.rawValue == raw } ?: SWIPE
    }
}

private object DecisionCompareModeSerializer : KSerializer<DecisionCompareMode> {
    override val descriptor = PrimitiveSerialDescriptor("DecisionCompareMode", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: DecisionCompareMode) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): DecisionCompareMode =
        DecisionCompareMode.fromRaw(decoder.decodeString())
}

/** Lifecycle state of a `decision` thread entry. */
@Serializable(with = DecisionStatusSerializer::class)
enum class DecisionStatus(val rawValue: String) {
    WAITING("waiting"),
    ANSWERED("answered"),
    WITHDRAWN("withdrawn"),
    EXPIRED("expired");

    companion object {
        fun fromRaw(raw: String?): DecisionStatus =
            entries.firstOrNull { it.rawValue == raw } ?: EXPIRED
    }
}

private object DecisionStatusSerializer : KSerializer<DecisionStatus> {
    override val descriptor = PrimitiveSerialDescriptor("DecisionStatus", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: DecisionStatus) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): DecisionStatus = DecisionStatus.fromRaw(decoder.decodeString())
}

/** Kind of answer submitted to `decisions.answer`. */
@Serializable(with = DecisionAnswerKindSerializer::class)
enum class DecisionAnswerKind(val rawValue: String) {
    PICK("pick"),
    REVISE("revise"),
    NONE("none");

    companion object {
        fun fromRaw(raw: String?): DecisionAnswerKind =
            entries.firstOrNull { it.rawValue == raw } ?: PICK
    }
}

private object DecisionAnswerKindSerializer : KSerializer<DecisionAnswerKind> {
    override val descriptor = PrimitiveSerialDescriptor("DecisionAnswerKind", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: DecisionAnswerKind) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): DecisionAnswerKind =
        DecisionAnswerKind.fromRaw(decoder.decodeString())
}

/** Visual preview attached to a decision option: a session blob image, an artifact, or HTML. */
@Serializable(with = DecisionOptionPreviewSerializer::class)
sealed class DecisionOptionPreview {
    /** Session blob id of a pre-rendered PNG preview when available, or null. */
    abstract val effectivePngBlob: String?

    data class Image(
        val blobId: String,
        val mime: String = "image/png",
        val pngBlob: String? = null,
        val width: Int? = null,
        val height: Int? = null,
        val alt: String? = null,
    ) : DecisionOptionPreview() {
        val blob: String get() = blobId
        val mimeType: String get() = mime
        override val effectivePngBlob: String?
            get() = pngBlob?.takeIf { it.isNotBlank() } ?: blobId.takeIf { it.isNotBlank() }
    }

    data class Artifact(
        val artifactId: String,
        val version: Int? = null,
        val path: String? = null,
        val pngBlob: String? = null,
        val width: Int? = null,
        val height: Int? = null,
    ) : DecisionOptionPreview() {
        val artifactVersion: Int? get() = version
        val frame: String? get() = path
        override val effectivePngBlob: String? get() = pngBlob?.takeIf { it.isNotBlank() }
    }

    data class Html(
        val html: String = "",
        val htmlBlob: String? = null,
        val pngBlob: String? = null,
        val width: Int? = null,
        val height: Int? = null,
    ) : DecisionOptionPreview() {
        override val effectivePngBlob: String? get() = pngBlob?.takeIf { it.isNotBlank() }
    }

    data class Unsupported(val kind: String) : DecisionOptionPreview() {
        override val effectivePngBlob: String? get() = null
    }
}

private object DecisionOptionPreviewSerializer : KSerializer<DecisionOptionPreview> {
    override val descriptor = buildClassSerialDescriptor("DecisionOptionPreview")

    override fun serialize(encoder: Encoder, value: DecisionOptionPreview) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("DecisionOptionPreview only supports JSON")
        val obj = when (value) {
            is DecisionOptionPreview.Image -> buildJsonObject {
                put("kind", "image")
                put("blob", value.blobId)
                put("mimeType", value.mime)
                value.pngBlob?.let { put("pngBlob", it) }
                value.width?.let { put("width", it) }
                value.height?.let { put("height", it) }
                value.alt?.let { put("alt", it) }
            }
            is DecisionOptionPreview.Artifact -> buildJsonObject {
                put("kind", "artifact")
                put("artifactId", value.artifactId)
                value.version?.let { put("artifactVersion", it) }
                value.path?.let { put("frame", it) }
                value.pngBlob?.let { put("pngBlob", it) }
                value.width?.let { put("width", it) }
                value.height?.let { put("height", it) }
            }
            is DecisionOptionPreview.Html -> buildJsonObject {
                put("kind", "html")
                value.htmlBlob?.let { put("htmlBlob", it) }
                if (value.html.isNotEmpty()) put("html", value.html)
                value.pngBlob?.let { put("pngBlob", it) }
                value.width?.let { put("width", it) }
                value.height?.let { put("height", it) }
            }
            is DecisionOptionPreview.Unsupported -> buildJsonObject {
                put("kind", value.kind)
            }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): DecisionOptionPreview {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("DecisionOptionPreview only supports JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("DecisionOptionPreview must be a JSON object")
        return when (val kind = obj.str("kind") ?: "") {
            "image" -> DecisionOptionPreview.Image(
                blobId = obj.str("blob") ?: obj.str("blobId") ?: "",
                mime = obj.str("mimeType") ?: obj.str("mime") ?: "image/png",
                pngBlob = obj.str("pngBlob"),
                width = obj.int("width"),
                height = obj.int("height"),
                alt = obj.str("alt"),
            )
            "artifact" -> DecisionOptionPreview.Artifact(
                artifactId = obj.str("artifactId") ?: "",
                version = obj.int("artifactVersion") ?: obj.int("version"),
                path = obj.str("frame") ?: obj.str("path"),
                pngBlob = obj.str("pngBlob"),
                width = obj.int("width"),
                height = obj.int("height"),
            )
            "html" -> DecisionOptionPreview.Html(
                html = obj.str("html") ?: "",
                htmlBlob = obj.str("htmlBlob"),
                pngBlob = obj.str("pngBlob"),
                width = obj.int("width"),
                height = obj.int("height"),
            )
            else -> DecisionOptionPreview.Unsupported(kind = kind)
        }
    }
}

/** One selectable option inside a visual decision card. */
@Serializable
data class DecisionOption(
    val id: String,
    val label: String = "",
    val summary: String = "",
    /** What the agent plans to do next if this option is picked. */
    val then: String? = null,
    /** `"current"` when this option represents the existing baseline. */
    val role: String? = null,
    val recommended: Boolean? = null,
    val preview: DecisionOptionPreview? = null,
) {
    val isCurrent: Boolean get() = role == "current"
}

/** Device attribution recorded on an answered decision (supports desktop `id` and legacy `clientId`). */
@Serializable(with = DecisionAnswerDeviceSerializer::class)
data class DecisionAnswerDevice(
    val clientId: String = "",
    val name: String? = null,
) {
    val id: String get() = clientId
}

private object DecisionAnswerDeviceSerializer : KSerializer<DecisionAnswerDevice> {
    override val descriptor = buildClassSerialDescriptor("DecisionAnswerDevice")

    override fun serialize(encoder: Encoder, value: DecisionAnswerDevice) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("DecisionAnswerDevice only supports JSON")
        jsonEncoder.encodeJsonElement(
            buildJsonObject {
                put("id", value.clientId)
                value.name?.let { put("name", it) }
            },
        )
    }

    override fun deserialize(decoder: Decoder): DecisionAnswerDevice {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("DecisionAnswerDevice only supports JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: return DecisionAnswerDevice()
        return DecisionAnswerDevice(
            clientId = obj.str("id") ?: obj.str("clientId") ?: "",
            name = obj.str("name"),
        )
    }
}

/** The user's recorded answer to a decision request. */
@Serializable(with = DecisionAnswerSerializer::class)
data class DecisionAnswer(
    val kind: DecisionAnswerKind,
    val optionId: String? = null,
    val optionLabel: String? = null,
    val note: String? = null,
    val at: Double = 0.0,
    val device: DecisionAnswerDevice? = null,
    val pendingDispatch: Boolean? = null,
    /** Epoch ms until which `decisions.undo` cancels dispatch locally before reaching the agent. */
    val undoUntil: Double? = null,
) {
    val answeredAt: Double get() = at
}

private object DecisionAnswerSerializer : KSerializer<DecisionAnswer> {
    override val descriptor = buildClassSerialDescriptor("DecisionAnswer")

    override fun serialize(encoder: Encoder, value: DecisionAnswer) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("DecisionAnswer only supports JSON")
        jsonEncoder.encodeJsonElement(
            buildJsonObject {
                put("kind", value.kind.rawValue)
                value.optionId?.let { put("optionId", it) }
                value.optionLabel?.let { put("optionLabel", it) }
                value.note?.let { put("note", it) }
                put("answeredAt", value.at)
                value.device?.let { put("device", ModelJson.encodeToJsonElement(it)) }
                value.pendingDispatch?.let { put("pendingDispatch", it) }
                value.undoUntil?.let { put("undoUntil", it) }
            },
        )
    }

    override fun deserialize(decoder: Decoder): DecisionAnswer {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("DecisionAnswer only supports JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("DecisionAnswer must be a JSON object")
        val kind = DecisionAnswerKind.fromRaw(obj.str("kind"))
        val at = obj.double("answeredAt") ?: obj.double("at") ?: 0.0
        val device = obj["device"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<DecisionAnswerDevice>(it) }.getOrNull()
        }
        return DecisionAnswer(
            kind = kind,
            optionId = obj.str("optionId"),
            optionLabel = obj.str("optionLabel"),
            note = obj.str("note"),
            at = at,
            device = device,
            pendingDispatch = obj.bool("pendingDispatch"),
            undoUntil = obj.double("undoUntil"),
        )
    }
}

/**
 * Fallback image captured when a decision option has no structured preview.
 * Supports both desktop `{ optionId, label, image: ContentRef }` and legacy `{ blobId, mime, ... }`.
 */
@Serializable(with = DecisionFallbackImageSerializer::class)
data class DecisionFallbackImage(
    val blobId: String = "",
    val mime: String = "image/png",
    val width: Int? = null,
    val height: Int? = null,
    val alt: String? = null,
    val optionId: String? = null,
    val label: String? = null,
    val image: ContentRef? = null,
) {
    /** Resolves a session blob id from either legacy [blobId] or desktop [image]. */
    val effectiveBlobId: String?
        get() = blobId.takeIf { it.isNotBlank() }
            ?: (image as? ContentRef.Image)?.blob?.takeIf { it.isNotBlank() }

    /** Resolves inline base64 data when carried on desktop [image]. */
    val effectiveInlineData: String?
        get() = (image as? ContentRef.Image)?.data?.takeIf { it.isNotBlank() }

    val effectiveMimeType: String
        get() = (image as? ContentRef.Image)?.mimeType?.takeIf { it.isNotBlank() } ?: mime
}

private object DecisionFallbackImageSerializer : KSerializer<DecisionFallbackImage> {
    override val descriptor = buildClassSerialDescriptor("DecisionFallbackImage")

    override fun serialize(encoder: Encoder, value: DecisionFallbackImage) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("DecisionFallbackImage only supports JSON")
        jsonEncoder.encodeJsonElement(
            buildJsonObject {
                value.optionId?.let { put("optionId", it) }
                value.label?.let { put("label", it) }
                if (value.image != null) {
                    put("image", ModelJson.encodeToJsonElement(value.image))
                } else {
                    put("blobId", value.blobId)
                    put("mime", value.mime)
                    value.width?.let { put("width", it) }
                    value.height?.let { put("height", it) }
                    value.alt?.let { put("alt", it) }
                }
            },
        )
    }

    override fun deserialize(decoder: Decoder): DecisionFallbackImage {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("DecisionFallbackImage only supports JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: return DecisionFallbackImage()
        val imageRef = obj["image"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<ContentRef>(it) }.getOrNull()
        }
        val imageBlob = (imageRef as? ContentRef.Image)?.blob.orEmpty()
        val imageMime = (imageRef as? ContentRef.Image)?.mimeType
        return DecisionFallbackImage(
            blobId = obj.str("blobId") ?: obj.str("blob") ?: imageBlob,
            mime = obj.str("mimeType") ?: obj.str("mime") ?: imageMime ?: "image/png",
            width = obj.int("width"),
            height = obj.int("height"),
            alt = obj.str("alt") ?: obj.str("label"),
            optionId = obj.str("optionId"),
            label = obj.str("label"),
            image = imageRef,
        )
    }
}

/** Archived snapshot of a previous round of the same decision (tolerates desktop snapshots without `id`). */
@Serializable(with = DecisionSnapshotSerializer::class)
data class DecisionSnapshot(
    val id: String = "",
    val version: Int? = null,
    val title: String = "",
    val context: String? = null,
    val prompt: String? = null,
    val compare: DecisionCompareMode = DecisionCompareMode.SWIPE,
    val options: List<DecisionOption> = emptyList(),
    val status: DecisionStatus = DecisionStatus.EXPIRED,
    val answer: DecisionAnswer? = null,
    val withdrawnReason: String? = null,
    val fallbackMarkdown: String? = null,
    val fallbackImages: List<DecisionFallbackImage>? = null,
    val at: Double? = null,
    val updatedAt: Double? = null,
) {
    val effectiveContext: String? get() = context?.takeIf { it.isNotBlank() } ?: prompt?.takeIf { it.isNotBlank() }
}

private object DecisionSnapshotSerializer : KSerializer<DecisionSnapshot> {
    override val descriptor = buildClassSerialDescriptor("DecisionSnapshot")

    override fun serialize(encoder: Encoder, value: DecisionSnapshot) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("DecisionSnapshot only supports JSON")
        jsonEncoder.encodeJsonElement(
            buildJsonObject {
                if (value.id.isNotEmpty()) put("id", value.id)
                value.version?.let { put("version", it) }
                put("title", value.title)
                value.effectiveContext?.let { put("context", it) }
                put("compare", value.compare.rawValue)
                put("options", ModelJson.encodeToJsonElement(value.options))
                put("status", value.status.rawValue)
                value.answer?.let { put("answer", ModelJson.encodeToJsonElement(it)) }
                value.withdrawnReason?.let { put("withdrawnReason", it) }
                value.fallbackMarkdown?.let { put("fallbackMarkdown", it) }
                value.fallbackImages?.let { put("fallbackImages", ModelJson.encodeToJsonElement(it)) }
                value.at?.let { put("at", it) }
                value.updatedAt?.let { put("updatedAt", it) }
            },
        )
    }

    override fun deserialize(decoder: Decoder): DecisionSnapshot {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("DecisionSnapshot only supports JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: return DecisionSnapshot()
        val version = obj.int("version")
        val id = obj.str("id") ?: "v${version ?: 0}"
        val context = obj.str("context") ?: obj.str("prompt")
        val options = (obj["options"] as? JsonArray)?.mapNotNull { el ->
            runCatching { ModelJson.decodeFromJsonElement<DecisionOption>(el) }.getOrNull()
        }.orEmpty()
        val answer = obj["answer"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<DecisionAnswer>(it) }.getOrNull()
        }
        val fallbackImages = (obj["fallbackImages"] as? JsonArray)?.mapNotNull { el ->
            runCatching { ModelJson.decodeFromJsonElement<DecisionFallbackImage>(el) }.getOrNull()
        }?.takeIf { it.isNotEmpty() }
        return DecisionSnapshot(
            id = id,
            version = version,
            title = obj.str("title") ?: "",
            context = context,
            prompt = context,
            compare = DecisionCompareMode.fromRaw(obj.str("compare")),
            options = options,
            status = DecisionStatus.fromRaw(obj.str("status")),
            answer = answer,
            withdrawnReason = obj.str("withdrawnReason"),
            fallbackMarkdown = obj.str("fallbackMarkdown"),
            fallbackImages = fallbackImages,
            at = obj.double("at"),
            updatedAt = obj.double("updatedAt"),
        )
    }
}

/** A `decision` entry in a session's thread asking the user to pick among visual/text options. */
@Serializable(with = DecisionEntrySerializer::class)
data class DecisionEntry(
    val id: String,
    val at: Double? = null,
    val title: String = "",
    val context: String? = null,
    val prompt: String? = context,
    val version: Int? = null,
    val blocking: Boolean = true,
    val compare: DecisionCompareMode = DecisionCompareMode.SWIPE,
    val options: List<DecisionOption> = emptyList(),
    val status: DecisionStatus = DecisionStatus.WAITING,
    val answer: DecisionAnswer? = null,
    val withdrawnReason: String? = null,
    val fallbackMarkdown: String? = null,
    val fallbackImages: List<DecisionFallbackImage>? = null,
    val history: List<DecisionSnapshot>? = null,
    val updatedAt: Double? = null,
) {
    /** Effective descriptive text preferring desktop `context` and falling back to legacy `prompt`. */
    val effectiveContext: String? get() = context?.takeIf { it.isNotBlank() } ?: prompt?.takeIf { it.isNotBlank() }

    /** True while the decision is waiting for the user's answer. */
    val isWaiting: Boolean get() = status == DecisionStatus.WAITING

    /** Options ordered with `role == "current"` first, preserving original order otherwise. */
    val orderedOptions: List<DecisionOption>
        get() {
            val current = options.filter { it.isCurrent }
            val others = options.filterNot { it.isCurrent }
            return current + others
        }

    /** Letter badge (`A`, `B`, `C`, ...) assigned to non-current options in display order; null for `current`. */
    fun optionLetter(optionId: String): String? {
        val letters = listOf("A", "B", "C", "D", "E", "F", "G", "H")
        val candidates = orderedOptions.filterNot { it.isCurrent }
        val index = candidates.indexOfFirst { it.id == optionId }
        return if (index in letters.indices) letters[index] else null
    }

    /** Short label used on primary button (`"A"`, `"Current"`, or the option's label). */
    fun shortLabel(option: DecisionOption): String {
        if (option.isCurrent) return option.label.ifBlank { "Current" }
        return optionLetter(option.id) ?: option.label
    }

    /** Option pre-selected when opening the dock: recommended, else first non-current, else first. */
    val defaultOptionId: String?
        get() {
            val ordered = orderedOptions
            return ordered.firstOrNull { it.recommended == true }?.id
                ?: ordered.firstOrNull { !it.isCurrent }?.id
                ?: ordered.firstOrNull()?.id
        }

    /** True when any option carries a visual preview or fallback images are present. */
    val hasVisualPreviews: Boolean
        get() = options.any { it.preview != null } || !fallbackImages.isNullOrEmpty()

    /** Resolves fallback image for [optionId] (matching by `optionId` first, then legacy positional index). */
    fun fallbackImageFor(optionId: String, orderedIndex: Int): DecisionFallbackImage? {
        val list = fallbackImages ?: return null
        return list.firstOrNull { it.optionId == optionId } ?: list.getOrNull(orderedIndex)
    }

    /** First artifact preview reference (`artifactId` to optional `version`), if any option uses an artifact. */
    fun artifactPreview(preferredOptionId: String? = null): Pair<String, Int?>? {
        if (preferredOptionId != null) {
            val preferred = options.firstOrNull { it.id == preferredOptionId }?.preview
            if (preferred is DecisionOptionPreview.Artifact) {
                return preferred.artifactId to preferred.version
            }
        }
        for (option in orderedOptions) {
            val preview = option.preview
            if (preview is DecisionOptionPreview.Artifact) {
                return preview.artifactId to preview.version
            }
        }
        return null
    }

    /** Whether Undo is still available for the answered decision at [nowMs]. */
    fun canUndo(nowMs: Double = System.currentTimeMillis().toDouble()): Boolean {
        if (status != DecisionStatus.ANSWERED) return false
        val ans = answer ?: return false
        if (ans.pendingDispatch == true) return true
        val undoUntil = ans.undoUntil ?: return false
        return undoUntil > nowMs
    }

    companion object {
        fun fromJson(json: JsonObject): DecisionEntry = ModelJson.decodeFromJsonElement(json)
    }
}

private object DecisionEntrySerializer : KSerializer<DecisionEntry> {
    override val descriptor = buildClassSerialDescriptor("DecisionEntry")

    override fun serialize(encoder: Encoder, value: DecisionEntry) {
        val jsonEncoder = encoder as? JsonEncoder
            ?: throw SerializationException("DecisionEntry only supports JSON")
        jsonEncoder.encodeJsonElement(
            buildJsonObject {
                put("kind", "decision")
                put("id", value.id)
                value.at?.let { put("at", it) }
                put("title", value.title)
                value.effectiveContext?.let { put("context", it) }
                value.version?.let { put("version", it) }
                put("blocking", value.blocking)
                put("compare", value.compare.rawValue)
                put("options", ModelJson.encodeToJsonElement(value.options))
                put("status", value.status.rawValue)
                value.answer?.let { put("answer", ModelJson.encodeToJsonElement(it)) }
                value.withdrawnReason?.let { put("withdrawnReason", it) }
                value.fallbackMarkdown?.let { put("fallbackMarkdown", it) }
                value.fallbackImages?.let { put("fallbackImages", ModelJson.encodeToJsonElement(it)) }
                value.history?.let { put("history", ModelJson.encodeToJsonElement(it)) }
                value.updatedAt?.let { put("updatedAt", it) }
            },
        )
    }

    override fun deserialize(decoder: Decoder): DecisionEntry {
        val jsonDecoder = decoder as? JsonDecoder
            ?: throw SerializationException("DecisionEntry only supports JSON")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject
            ?: throw SerializationException("DecisionEntry must be a JSON object")
        val id = obj.str("id") ?: throw SerializationException("DecisionEntry missing id")
        val context = obj.str("context") ?: obj.str("prompt")
        val options = (obj["options"] as? JsonArray)?.mapNotNull { el ->
            runCatching { ModelJson.decodeFromJsonElement<DecisionOption>(el) }.getOrNull()
        }.orEmpty()
        val answer = obj["answer"]?.takeIf { it !is JsonNull }?.let {
            runCatching { ModelJson.decodeFromJsonElement<DecisionAnswer>(it) }.getOrNull()
        }
        val fallbackImages = (obj["fallbackImages"] as? JsonArray)?.mapNotNull { el ->
            runCatching { ModelJson.decodeFromJsonElement<DecisionFallbackImage>(el) }.getOrNull()
        }?.takeIf { it.isNotEmpty() }
        val history = (obj["history"] as? JsonArray)?.mapNotNull { el ->
            runCatching { ModelJson.decodeFromJsonElement<DecisionSnapshot>(el) }.getOrNull()
        }?.takeIf { it.isNotEmpty() }
        return DecisionEntry(
            id = id,
            at = obj.double("at"),
            title = obj.str("title") ?: "",
            context = context,
            prompt = context,
            version = obj.int("version"),
            blocking = obj.bool("blocking") ?: true,
            compare = DecisionCompareMode.fromRaw(obj.str("compare")),
            options = options,
            status = DecisionStatus.fromRaw(obj.str("status")),
            answer = answer,
            withdrawnReason = obj.str("withdrawnReason"),
            fallbackMarkdown = obj.str("fallbackMarkdown"),
            fallbackImages = fallbackImages,
            history = history,
            updatedAt = obj.double("updatedAt"),
        )
    }
}

/** Response from `decisions.answer`. */
@Serializable
data class DecisionAnswerResult(
    val answeredAt: Double,
    val undoUntil: Double? = null,
)

/** Response from `decisions.undo`. */
@Serializable
data class DecisionUndoResult(
    val dispatched: Boolean = false,
)

// ============================================================================
// Cross-host Remote Delegation Thread Entry (`remote_delegation`)
// ============================================================================

/**
 * Record of a user-initiated cross-host delegation stored in the origin session's thread:
 * written once when the target session starts (`phase == "started"`) and once when it settles (`phase == "report"`).
 */
@Serializable
data class RemoteDelegationEntry(
    val id: String,
    val delegationId: String,
    val phase: String,
    val targetHostId: String? = null,
    val targetHostName: String = "",
    val targetHostPlatform: String? = null,
    val targetSessionId: String = "",
    val targetProjectPath: String? = null,
    val targetProjectName: String? = null,
    val targetAgentId: String = "",
    val targetAgentName: String = "",
    val targetTitle: String = "",
    val promptPreview: String? = null,
    val outcome: String? = null,
    val summary: String? = null,
    val error: String? = null,
    val at: Double = 0.0,
    val after: String? = null,
) {
    val isStarted: Boolean get() = phase == "started"
    val isReport: Boolean get() = phase == "report"
}
