package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.RoutineChange
import sh.kettu.kit.model.RoutineChangeEntry
import sh.kettu.kit.model.RoutineDraft
import sh.kettu.kit.model.RoutineList
import sh.kettu.kit.model.RoutineRun
import sh.kettu.kit.model.RunPage
import sh.kettu.kit.model.StepPick
import sh.kettu.kit.model.TaskStart
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.WorkflowEntry
import sh.kettu.kit.model.WorkflowFile
import sh.kettu.kit.model.WorkflowRefresh
import sh.kettu.kit.model.WorkflowSettings
import sh.kettu.kit.model.WorkflowSuggestion

// ============================================================================
// Workflow Tasks、Workflow 库、Workflow Suggestions 与 Routines RPC
// （1:1 对照 HostClient+Tasks.swift / WorkflowSuggestion.swift / HostClient+Routines.swift）
// ============================================================================

// ----------------------------------------------------------------------------
// Workflow Tasks
// ----------------------------------------------------------------------------

suspend fun HostClient.tasks(): List<TaskSummary> = call("tasks.list")

suspend fun HostClient.task(taskId: String): TaskView =
    call("tasks.get", buildJsonObject { put("taskId", taskId) })

suspend fun HostClient.taskSessions(taskId: String): List<sh.kettu.kit.model.SessionSummary> =
    call("tasks.sessions", buildJsonObject { put("taskId", taskId) })

suspend fun HostClient.startTask(start: TaskStart): TaskView =
    call("tasks.start", start.toJson())

suspend fun HostClient.reviewRound(
    taskId: String,
    roundId: String,
    approve: Boolean,
    note: String?,
): TaskView = call("tasks.review", buildJsonObject {
    put("taskId", taskId)
    put("roundId", roundId)
    put("approve", approve)
    if (note != null) put("note", note)
})

suspend fun HostClient.answerStep(
    taskId: String,
    roundId: String,
    outcome: String,
    note: String?,
): TaskView = call("tasks.answer", buildJsonObject {
    put("taskId", taskId)
    put("roundId", roundId)
    put("outcome", outcome)
    if (note != null) put("note", note)
})

suspend fun HostClient.retryStep(
    taskId: String,
    stepId: String,
    note: String?,
): TaskView = call("tasks.retry", buildJsonObject {
    put("taskId", taskId)
    put("stepId", stepId)
    if (note != null) put("note", note)
})

suspend fun HostClient.cancelTask(taskId: String): TaskView =
    call("tasks.cancel", buildJsonObject { put("taskId", taskId) })

suspend fun HostClient.deleteTask(taskId: String) {
    send("tasks.delete", buildJsonObject { put("taskId", taskId) })
}

suspend fun HostClient.addTaskNote(taskId: String, text: String): TaskView =
    call("tasks.note", buildJsonObject {
        put("taskId", taskId)
        put("text", text)
    })

suspend fun HostClient.pinStep(taskId: String, stepId: String, pick: StepPick?): TaskView =
    call("tasks.pin", buildJsonObject {
        put("taskId", taskId)
        put("stepId", stepId)
        put("pick", pick?.toWireJson() ?: JsonNull)
    })

suspend fun HostClient.updateTask(
    taskId: String,
    title: String? = null,
    pinned: Boolean? = null,
    archived: Boolean? = null,
    unread: Boolean? = null,
): TaskView = call("tasks.update", buildJsonObject {
    put("taskId", taskId)
    if (title != null) put("title", title)
    if (pinned != null) put("pinned", pinned)
    if (archived != null) put("archived", archived)
    if (unread != null) put("unread", unread)
})

suspend fun HostClient.saveTaskWorkflow(taskId: String): WorkflowEntry =
    call("tasks.saveWorkflow", buildJsonObject { put("taskId", taskId) })

suspend fun HostClient.publishTaskWorkflow(taskId: String) {
    send("tasks.publishWorkflow", buildJsonObject { put("taskId", taskId) })
}

// ----------------------------------------------------------------------------
// Workflows 库与建议卡片
// ----------------------------------------------------------------------------

suspend fun HostClient.workflows(): List<WorkflowEntry> = call("workflows.list")

suspend fun HostClient.workflow(workflowId: String): WorkflowFile =
    call("workflows.read", buildJsonObject { put("workflowId", workflowId) })

suspend fun HostClient.addWorkflow(url: String): WorkflowEntry =
    call("workflows.add", buildJsonObject {
        put("kind", "url")
        put("url", url)
    })

suspend fun HostClient.addWorkflow(fileName: String, text: String): WorkflowEntry =
    call("workflows.add", buildJsonObject {
        put("kind", "file")
        put("name", fileName)
        put("text", text)
    })

suspend fun HostClient.refreshWorkflow(workflowId: String): WorkflowRefresh =
    call("workflows.update", buildJsonObject { put("workflowId", workflowId) })

suspend fun HostClient.approveWorkflow(workflowId: String, hash: String): WorkflowEntry =
    call("workflows.approve", buildJsonObject {
        put("workflowId", workflowId)
        put("hash", hash)
    })

suspend fun HostClient.removeWorkflow(workflowId: String) {
    send("workflows.remove", buildJsonObject { put("workflowId", workflowId) })
}

suspend fun HostClient.pinWorkflowStep(
    workflowId: String,
    stepId: String,
    pick: StepPick?,
): WorkflowEntry = call("workflows.pin", buildJsonObject {
    put("workflowId", workflowId)
    put("stepId", stepId)
    put("pick", pick?.toWireJson() ?: JsonNull)
})

/** 切换本机库中单个 Workflow 的启停状态（关闭后新建会话与 Agent 建议自动跳过）。 */
suspend fun HostClient.setWorkflowEnabled(
    workflowId: String,
    enabled: Boolean,
): WorkflowEntry = call("workflows.setEnabled", buildJsonObject {
    put("workflowId", workflowId)
    put("enabled", enabled)
})

suspend fun HostClient.workflowSettings(): WorkflowSettings = call("workflows.settings")

suspend fun HostClient.setWorkflowSettings(
    suggest: Boolean? = null,
    autoPick: Map<String, Boolean?>? = null,
): WorkflowSettings = call("workflows.setSettings", buildJsonObject {
    if (suggest != null) put("suggest", suggest)
    if (autoPick != null) {
        put("autoPick", JsonObject(autoPick.mapValues { it.value?.let { b -> JsonPrimitive(b) } ?: JsonNull }))
    }
})

suspend fun HostClient.workflowSuggestions(sessionId: String): List<WorkflowSuggestion> {
    val list = channel.request("workflows.suggestions", buildJsonObject { put("sessionId", sessionId) }) as? JsonArray
        ?: return emptyList()
    return list.mapNotNull { runCatching { ModelJson.decodeFromJsonElement<WorkflowSuggestion>(it) }.getOrNull() }
}

suspend fun HostClient.workflowSuggestionFile(id: String): String {
    val result = channel.request("workflows.suggestionFile", buildJsonObject { put("id", id) }) as? JsonObject
    return result?.str("text") ?: ""
}

suspend fun HostClient.answerWorkflowSuggestion(
    id: String,
    reply: WorkflowSuggestion.Reply,
    agentId: String? = null,
    options: Map<String, ConfigValue> = emptyMap(),
): WorkflowSuggestion = call("workflows.answerSuggestion", buildJsonObject {
    put("id", id)
    put("answer", reply.rawValue)
    if (agentId != null) put("agentId", agentId)
    if (options.isNotEmpty()) put("options", JsonObject(options.mapValues { it.value.toJsonElement() }))
})

// ----------------------------------------------------------------------------
// Routines 定时自动化任务
// ----------------------------------------------------------------------------

suspend fun HostClient.routines(): RoutineList = call("routines.list")

suspend fun HostClient.createRoutine(draft: RoutineDraft): Routine =
    call("routines.create", draft.toJson())

suspend fun HostClient.updateRoutine(routineId: String, changes: List<RoutineChange>): Routine {
    val merged = linkedMapOf<String, JsonElement>()
    for (change in changes) {
        merged.putAll(change.toJsonFields())
    }
    return call("routines.update", buildJsonObject {
        put("routineId", routineId)
        put("changes", JsonObject(merged))
    })
}

suspend fun HostClient.deleteRoutine(routineId: String) {
    send("routines.delete", buildJsonObject { put("routineId", routineId) })
}

suspend fun HostClient.runNow(routineId: String): RoutineRun =
    call("routines.runNow", buildJsonObject { put("routineId", routineId) })

suspend fun HostClient.runs(routineId: String, before: Double? = null): RunPage =
    call("routines.runs", buildJsonObject {
        put("routineId", routineId)
        if (before != null) {
            if (before.isFinite() && before % 1.0 == 0.0) {
                put("before", before.toLong())
            } else {
                put("before", before)
            }
        }
    })

suspend fun HostClient.markSeen(routineId: String) {
    send("routines.markSeen", buildJsonObject { put("routineId", routineId) })
}

suspend fun HostClient.cancelRun(runId: String) {
    send("routines.cancelRun", buildJsonObject { put("runId", runId) })
}

/** Confirms or declines a routine creation, update, deletion, or run confirmation card. */
suspend fun HostClient.answerRoutineChange(
    sessionId: String,
    entryId: String,
    decision: RoutineChangeEntry.Decision,
) {
    send(
        "routines.answerChange",
        buildJsonObject {
            put("sessionId", sessionId)
            put("entryId", entryId)
            put("decision", decision.rawValue)
        },
    )
}
