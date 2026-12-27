package sh.kettu.kit.client

import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.DeviceAccessEntry
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.NewWorktree
import sh.kettu.kit.model.OlderPage
import sh.kettu.kit.model.OpenRequests
import sh.kettu.kit.model.PinScope
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectMcpEntry
import sh.kettu.kit.model.QuestionAnswer
import sh.kettu.kit.model.QueuedComments
import sh.kettu.kit.model.SessionProviderArg
import sh.kettu.kit.model.SessionSnapshot
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.UserContent

// ============================================================================
// 主机强类型 RPC 客户端核心（1:1 对照 HostClient.swift）
// ============================================================================

/**
 * 基于 [HostChannel] 的强类型 Kettu 主机 RPC 客户端。
 * 所有方法名、参数键名与返回值结构与桌面端 / iOS 协议 1:1 对齐。
 */
class HostClient(
    val channel: HostChannel,
    private val nowMs: () -> Long = System::currentTimeMillis,
    /** Told of every session snapshot read, with when it was asked for by [nowMs]. */
    private val onSnapshot: (snapshot: SessionSnapshot, sentAtMs: Long) -> Unit = { _, _ -> },
) {
    /** Sends an RPC request and decodes the strongly typed result; throws if empty/null. */
    internal suspend inline fun <reified T> call(
        method: String,
        params: JsonObject = JsonObject(emptyMap()),
        binaryUploads: Map<String, ByteArray> = emptyMap(),
    ): T {
        val raw = if (binaryUploads.isEmpty()) {
            channel.request(method, params)
        } else {
            channel.request(method, params, binaryUploads)
        } ?: throw HostRpcException("internal", "主机对 $method 返回了空响应")
        return ModelJson.decodeFromJsonElement(raw)
    }

    /** 发送 RPC 请求并允许返回 null（对应主机合法返回 `null` 的接口）。 */
    internal suspend inline fun <reified T> callNullable(
        method: String,
        params: JsonObject = JsonObject(emptyMap()),
    ): T? {
        val raw = channel.request(method, params)
        if (raw == null || raw is JsonNull) return null
        return ModelJson.decodeFromJsonElement(raw)
    }

    /** 发送仅关注成功与否的无返回值 RPC 请求。 */
    internal suspend fun send(
        method: String,
        params: JsonObject = JsonObject(emptyMap()),
    ) {
        channel.request(method, params)
    }

    // ------------------------------------------------------------------------
    // Agents 与 Projects 基础读取
    // ------------------------------------------------------------------------

    suspend fun agents(): List<AgentStatus> = call("agents.list")

    suspend fun agentOptions(): List<AgentOptions> = call("agents.options")

    suspend fun projects(): List<Project> = call("projects.list")

    // ------------------------------------------------------------------------
    // 会话列表、生命周期与消息发送
    // ------------------------------------------------------------------------

    suspend fun sessions(): List<SessionSummary> = call("sessions.list")

    /**
     * 拉取会话列表增量（兼容 `session-list-delta` 新主机与仅返回数组的旧主机）：
     * - 新主机返回 JSON 对象 `{ revision, full, changed, removed }` 时直接解码为 [SessionListDelta]；
     * - 旧主机忽略 `since` 仍返回 JSON 数组时，兼容包装为 `SessionListDelta(revision = 0, full = true, changed = list, removed = emptyList())`。
     */
    suspend fun sessionsDelta(
        since: Long? = null,
        projectPath: String? = null,
    ): SessionListDelta {
        val params = buildJsonObject {
            if (projectPath != null) put("projectPath", projectPath)
            if (since != null) put("since", since)
        }
        val raw = channel.request("sessions.list", params)
            ?: throw HostRpcException("internal", "主机对 sessions.list 返回了空响应")
        return when (raw) {
            is JsonObject -> ModelJson.decodeFromJsonElement<SessionListDelta>(raw)
            is JsonArray -> SessionListDelta(
                revision = 0L,
                full = true,
                changed = ModelJson.decodeFromJsonElement(raw),
                removed = emptyList(),
            )
            else -> throw HostRpcException("internal", "主机对 sessions.list 返回了无效响应")
        }
    }

    /** 返回会话列表及主机是否支持实时轮次状态字段（`turnStartedAt`）。 */
    suspend fun sessionsAndRunState(): SessionsWithRunState {
        val raw = channel.request("sessions.list")
            ?: throw HostRpcException("internal", "主机对 sessions.list 返回了空响应")
        val runState = (raw as? JsonArray)?.any { el ->
            val obj = el as? JsonObject
            obj != null && obj["turnStartedAt"] != null && obj["turnStartedAt"] !is JsonNull
        } ?: false
        return SessionsWithRunState(
            sessions = ModelJson.decodeFromJsonElement(raw),
            runState = runState,
        )
    }

    suspend fun createSession(
        agentId: String,
        projectPath: String?,
        options: Map<String, ConfigValue> = emptyMap(),
        prompt: List<UserContent>?,
        preparedId: String? = null,
        parentId: String? = null,
        worktree: NewWorktree? = null,
        role: String? = null,
        provider: SessionProviderArg? = null,
    ): SessionSummary {
        val params = buildJsonObject {
            put("agentId", agentId)
            put("projectPath", projectPath?.let { JsonPrimitive(it) } ?: JsonNull)
            put("options", JsonObject(options.mapValues { it.value.toJsonElement() }))
            if (prompt != null) put("prompt", ModelJson.encodeToJsonElement(prompt))
            if (preparedId != null) put("preparedId", preparedId)
            if (parentId != null) put("parentId", parentId)
            if (worktree != null) put("worktree", worktree.toJson())
            if (role != null) put("role", role)
            if (provider != null) put("provider", provider.toJsonElement())
        }
        return call("sessions.create", params)
    }

    /** Opens this connection's prepared session to fetch live model-specific config options. */
    suspend fun prepareSession(
        agentId: String,
        projectPath: String?,
        options: Map<String, ConfigValue> = emptyMap(),
        parentId: String? = null,
        replace: Boolean = false,
        provider: SessionProviderArg? = null,
    ): SessionSummary {
        val params = buildJsonObject {
            put("agentId", agentId)
            put("projectPath", projectPath?.let { JsonPrimitive(it) } ?: JsonNull)
            if (parentId != null) put("parentId", parentId)
            if (options.isNotEmpty()) put("options", JsonObject(options.mapValues { it.value.toJsonElement() }))
            if (replace) put("replace", true)
            if (provider != null) put("provider", provider.toJsonElement())
        }
        return call("sessions.prepare", params)
    }

    /** 丢弃尚未发送首条消息的预热会话。 */
    suspend fun discardSession(sessionId: String) {
        send("sessions.discard", buildJsonObject { put("sessionId", sessionId) })
    }

    suspend fun open(sessionId: String): SessionSnapshot = readingClock {
        call("sessions.open", buildJsonObject { put("sessionId", sessionId) })
    }

    private inline fun readingClock(read: () -> SessionSnapshot): SessionSnapshot {
        val sentAtMs = nowMs()
        return read().also { onSnapshot(it, sentAtMs) }
    }

    /** 在同一往返内先订阅 `sessions.watch` 再紧跟 `sessions.open`，避免漏掉快照后的首条补丁。 */
    suspend fun watchAndOpen(sessionId: String): SessionSnapshot = coroutineScope {
        val sentAtMs = nowMs()
        val params = buildJsonObject { put("sessionId", sessionId) }
        val watchJob = async(start = CoroutineStart.UNDISPATCHED) {
            channel.request("sessions.watch", params)
        }
        val openJob = async(start = CoroutineStart.UNDISPATCHED) {
            channel.request("sessions.open", params)
        }
        watchJob.await()
        val raw = openJob.await()
            ?: throw HostRpcException("internal", "主机对 sessions.open 返回了空响应")
        ModelJson.decodeFromJsonElement<SessionSnapshot>(raw).also { onSnapshot(it, sentAtMs) }
    }

    suspend fun snapshot(sessionId: String, from: Int? = null): SessionSnapshot = readingClock {
        call(
            "sessions.snapshot",
            buildJsonObject {
                put("sessionId", sessionId)
                if (from != null) put("from", from)
            },
        )
    }

    /** 读取单条完整条目 JSON（用于展开摘要化的工具调用内容）。 */
    suspend fun entry(sessionId: String, entryId: String): JsonObject =
        call("sessions.entry", buildJsonObject {
            put("sessionId", sessionId)
            put("entryId", entryId)
        })

    /** 读取会话中所有等待用户回答的原始条目列表。 */
    suspend fun openRequests(sessionId: String): List<JsonObject> {
        val result = channel.request("sessions.requests", buildJsonObject { put("sessionId", sessionId) }) as? JsonObject
        val entriesEl = result?.get("entries") ?: JsonArray(emptyList())
        return ModelJson.decodeFromJsonElement(entriesEl)
    }

    /** 读取会话待办请求完整结构（含开始等待时间与 Workflow 建议卡片）。 */
    suspend fun requests(sessionId: String): OpenRequests =
        call("sessions.requests", buildJsonObject { put("sessionId", sessionId) })

    /** 向上翻页读取历史对话；传入 `from` 时会一直拉回包含该位置的完整轮次。 */
    suspend fun page(sessionId: String, before: Int, from: Int? = null): OlderPage =
        call("sessions.page", buildJsonObject {
            put("sessionId", sessionId)
            put("before", before)
            if (from != null) put("from", from)
        })

    suspend fun watch(sessionId: String) {
        send("sessions.watch", buildJsonObject { put("sessionId", sessionId) })
    }

    suspend fun unwatch(sessionId: String) {
        send("sessions.unwatch", buildJsonObject { put("sessionId", sessionId) })
    }

    /** 通知主机本设备当前在前台展示的会话列表（用于清未读、保活空闲 Agent 与在线查看者）。 */
    suspend fun show(sessionIds: List<String>) {
        send("sessions.show", buildJsonObject {
            put("sessionIds", JsonArray(sessionIds.map { JsonPrimitive(it) }))
        })
    }

    /** 用户开始在空闲会话输入时提前挂载已被释放的 Agent；旧主机返回 `unknown_method` 时静默忽略。 */
    suspend fun attachEarly(sessionId: String) {
        try {
            send("sessions.attachEarly", buildJsonObject { put("sessionId", sessionId) })
        } catch (e: HostRpcException) {
            if (e.code != "unknown_method") throw e
        }
    }

    /** Sends a message. The host runs each [requestId] once, however often it comes. */
    suspend fun prompt(sessionId: String, content: List<UserContent>, requestId: String? = null) {
        send("sessions.prompt", buildJsonObject {
            put("sessionId", sessionId)
            put("content", ModelJson.encodeToJsonElement(content))
            if (requestId != null) put("requestId", requestId)
        })
    }

    /** 将消息排入运行中轮次的队列；若主机直接发送则返回 null，否则返回队列项 ID。 */
    suspend fun queue(
        sessionId: String,
        content: List<UserContent>,
        comments: QueuedComments? = null,
        requestId: String? = null,
    ): String? {
        val params = buildJsonObject {
            put("sessionId", sessionId)
            put("content", ModelJson.encodeToJsonElement(content))
            if (comments != null) put("comments", ModelJson.encodeToJsonElement(comments))
            if (requestId != null) put("requestId", requestId)
        }
        val result = channel.request("sessions.queue", params) as? JsonObject
        return result?.str("itemId")
    }

    /**
     * Whether a message sent with [requestId] to [scope], a session or a Bot, has arrived
     * (`sessions.checkSend`). Older hosts answer `unknown_method`.
     */
    suspend fun checkSend(scope: String, requestId: String): Boolean {
        val result = channel.request("sessions.checkSend", buildJsonObject {
            put("scope", scope)
            put("requestId", requestId)
        }) as? JsonObject
        return (result?.get("sent") as? JsonPrimitive)?.booleanOrNull == true
    }

    suspend fun unqueue(sessionId: String, itemId: String) {
        send("sessions.unqueue", buildJsonObject {
            put("sessionId", sessionId)
            put("itemId", itemId)
        })
    }

    suspend fun steer(sessionId: String, itemId: String) {
        send("sessions.steer", buildJsonObject {
            put("sessionId", sessionId)
            put("itemId", itemId)
        })
    }

    suspend fun sendNow(sessionId: String, itemId: String) {
        send("sessions.sendNow", buildJsonObject {
            put("sessionId", sessionId)
            put("itemId", itemId)
        })
    }

    suspend fun resumeQueue(sessionId: String) {
        send("sessions.resumeQueue", buildJsonObject { put("sessionId", sessionId) })
    }

    suspend fun cancel(sessionId: String) {
        send("sessions.cancel", buildJsonObject { put("sessionId", sessionId) })
    }

    suspend fun retry(sessionId: String) {
        send("sessions.retry", buildJsonObject { put("sessionId", sessionId) })
    }

    suspend fun setConfigOption(sessionId: String, optionId: String, value: ConfigValue) {
        send("sessions.setConfigOption", buildJsonObject {
            put("sessionId", sessionId)
            put("optionId", optionId)
            put("value", value.toJsonElement())
        })
    }

    /** 重新拉取该会话 Agent 的模型列表；对 0.1.10 之前的旧主机静默忽略 `unknown_method`。 */
    suspend fun refreshModels(sessionId: String) {
        try {
            send("sessions.refreshModels", buildJsonObject { put("sessionId", sessionId) })
        } catch (e: HostRpcException) {
            if (e.code != "unknown_method") throw e
        }
    }

    /** 重命名会话；传入 null 恢复为 Agent 自动标题。 */
    suspend fun rename(sessionId: String, title: String?) {
        send("sessions.rename", buildJsonObject {
            put("sessionId", sessionId)
            put("title", title?.let { JsonPrimitive(it) } ?: JsonNull)
        })
    }

    /**
     * Pins or unpins a session (`sessions.pin`).
     * Without [sidebarPins], `"sidebar"` is never sent and scratch sessions cannot use `"project"`.
     */
    suspend fun pin(
        sessionId: String,
        pinned: Boolean,
        scope: PinScope? = null,
        sidebarPins: Boolean = true,
        scratch: Boolean = false,
    ) {
        if (pinned && !sidebarPins) {
            if (scope == PinScope.SIDEBAR) {
                throw HostRpcException("unsupported", "Host does not support global sidebar pins")
            }
            if (scope == PinScope.PROJECT && scratch) {
                throw HostRpcException("unsupported", "Host does not support pinning No project sessions in place")
            }
        }
        val wireScope = if (pinned) scope else null
        send("sessions.pin", buildJsonObject {
            put("sessionId", sessionId)
            put("pinned", pinned)
            if (wireScope != null) put("scope", wireScope.rawValue)
        })
    }

    suspend fun archive(sessionId: String, subSessions: Boolean = true) {
        send("sessions.archive", buildJsonObject {
            put("sessionId", sessionId)
            if (!subSessions) put("subSessions", false)
        })
    }

    suspend fun unarchive(sessionId: String) {
        send("sessions.unarchive", buildJsonObject { put("sessionId", sessionId) })
    }

    suspend fun delete(sessionId: String) {
        send("sessions.delete", buildJsonObject { put("sessionId", sessionId) })
    }

    suspend fun markUnread(sessionId: String, unread: Boolean) {
        send("sessions.markUnread", buildJsonObject {
            put("sessionId", sessionId)
            put("unread", unread)
        })
    }

    suspend fun fork(sessionId: String, entryId: String? = null): SessionSummary =
        call("sessions.fork", buildJsonObject {
            put("sessionId", sessionId)
            if (entryId != null) put("entryId", entryId)
        })

    /**
     * Rewinds the session to before [entryId], setting aside turns from it onward until the next
     * send and returning the message content for the composer. [draft] is saved on the host so
     * [putBack] can restore what the composer held before the edit.
     */
    suspend fun rewind(
        sessionId: String,
        entryId: String,
        draft: List<UserContent>,
    ): List<UserContent> {
        val result = channel.request(
            "sessions.rewind",
            buildJsonObject {
                put("sessionId", sessionId)
                put("entryId", entryId)
                put("draft", ModelJson.encodeToJsonElement(draft))
            },
        ) as? JsonObject
        val raw = result?.get("content") ?: return emptyList()
        return ModelJson.decodeFromJsonElement(raw)
    }

    /** Restores the turns set aside by [rewind] and returns the draft saved before the edit. */
    suspend fun putBack(sessionId: String): List<UserContent> {
        val result = channel.request(
            "sessions.putBack",
            buildJsonObject { put("sessionId", sessionId) },
        ) as? JsonObject
        val raw = result?.get("draft") ?: return emptyList()
        return ModelJson.decodeFromJsonElement(raw)
    }

    // ------------------------------------------------------------------------
    // 权限审批、问答、切换 Agent、设备与项目 MCP 授权
    // ------------------------------------------------------------------------

    suspend fun respondToPermission(
        sessionId: String,
        requestId: String,
        optionId: String,
        note: String? = null,
    ) {
        send("permissions.respond", buildJsonObject {
            put("sessionId", sessionId)
            put("requestId", requestId)
            put("optionId", optionId)
            val trimmedNote = note?.trim()
            if (!trimmedNote.isNullOrEmpty()) put("note", trimmedNote)
        })
    }

    /**
     * Submits answers to a pending question request.
     * Omits `text` when null or blank so the host validator receives `undefined` instead of `null`.
     */
    suspend fun respondToQuestions(
        sessionId: String,
        requestId: String,
        answers: List<QuestionAnswer>,
    ) {
        val normalized = answers.map { answer ->
            val trimmed = answer.text?.trim()?.takeIf { it.isNotEmpty() }
            if (trimmed == answer.text) answer else answer.copy(text = trimmed)
        }
        send("permissions.respond", buildJsonObject {
            put("sessionId", sessionId)
            put("requestId", requestId)
            put("answers", ModelJson.encodeToJsonElement(normalized))
        })
    }

    suspend fun switchAgent(
        sessionId: String,
        agentId: String,
        content: List<UserContent>,
        options: Map<String, ConfigValue> = emptyMap(),
        summarize: Boolean = false,
        provider: SessionProviderArg? = null,
        requestId: String? = null,
    ) {
        send("sessions.switchAgent", buildJsonObject {
            put("sessionId", sessionId)
            put("agentId", agentId)
            put("content", ModelJson.encodeToJsonElement(content))
            if (options.isNotEmpty()) put("options", JsonObject(options.mapValues { it.value.toJsonElement() }))
            if (summarize) put("summarize", true)
            if (provider != null) put("provider", provider.toJsonElement())
            if (requestId != null) put("requestId", requestId)
        })
    }

    suspend fun answerDeviceAccess(
        sessionId: String,
        entryId: String,
        choice: DeviceAccessEntry.Choice,
    ) {
        send("devices.answerAccess", buildJsonObject {
            put("sessionId", sessionId)
            put("entryId", entryId)
            put("decision", choice.rawValue)
        })
    }

    suspend fun answerProjectMcp(
        sessionId: String,
        entryId: String,
        choice: ProjectMcpEntry.Choice,
    ) {
        send("sessions.answerProjectMcp", buildJsonObject {
            put("sessionId", sessionId)
            put("entryId", entryId)
            put("decision", choice.rawValue)
        })
    }
}

/** `sessionsAndRunState` 返回结果。 */
data class SessionsWithRunState(
    val sessions: List<SessionSummary>,
    val runState: Boolean,
)

/** `sessions.list` 带 `since` 参数返回的增量同步结构（1:1 对齐主机 `SessionListDelta`）。 */
@Serializable
data class SessionListDelta(
    val revision: Long,
    val full: Boolean,
    val changed: List<SessionSummary> = emptyList(),
    val removed: List<String> = emptyList(),
)
