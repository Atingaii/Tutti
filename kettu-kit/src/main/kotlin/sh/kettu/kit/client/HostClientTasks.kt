package sh.kettu.kit.client

import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.model.CircuitBreakerKind
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.PinScope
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
import sh.kettu.kit.model.TaskWorktreeRemoved
import sh.kettu.kit.model.WorkflowContinueAction
import sh.kettu.kit.model.WorkflowEntry
import sh.kettu.kit.model.WorkflowFile
import sh.kettu.kit.model.WorkflowHostCapabilities
import sh.kettu.kit.model.WorkflowRefresh
import sh.kettu.kit.model.WorkflowSettings
import sh.kettu.kit.model.WorkflowSuggestion
import sh.kettu.kit.model.WorkflowTaskInterruption
import sh.kettu.kit.model.WorktreeInspection
import sh.kettu.kit.model.resolveWorkflowTaskInterruption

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

suspend fun HostClient.reopenRound(
    taskId: String,
    roundId: String,
    note: String? = null,
): TaskView = call("tasks.reopenRound", buildJsonObject {
    put("taskId", taskId)
    put("roundId", roundId)
    if (note != null) put("note", note)
})

suspend fun HostClient.retriggerStep(
    taskId: String,
    stepId: String,
    text: String? = null,
    requestId: String? = null,
): TaskView = call("tasks.retriggerStep", buildJsonObject {
    put("taskId", taskId)
    put("stepId", stepId)
    if (text != null) put("text", text)
    if (requestId != null) put("requestId", requestId)
})

suspend fun HostClient.extendCircuitBreaker(
    taskId: String,
    addRounds: Int? = null,
    addDurationMinutes: Int? = null,
    unlimited: Boolean? = null,
    note: String? = null,
): TaskView = call("tasks.extendCircuitBreaker", buildJsonObject {
    put("taskId", taskId)
    if (addRounds != null) put("addRounds", addRounds)
    if (addDurationMinutes != null) put("addDurationMinutes", addDurationMinutes)
    if (unlimited != null) put("unlimited", unlimited)
    if (note != null) put("note", note)
})

/** Outcome of attempting to continue an interrupted/stopped workflow task. */
sealed interface WorkflowContinueOutcome {
    /** The recovery RPC succeeded and returned the updated task view. */
    data class Continued(val view: TaskView) : WorkflowContinueOutcome

    /**
     * The task state already changed elsewhere (or `tasks.retry` returned `conflict`), so no
     * destructive re-run was sent; callers should adopt [view] and notify neutrally.
     */
    data class AlreadyContinued(val view: TaskView?) : WorkflowContinueOutcome

    /** The connected computer predates [method] and cannot perform this action. */
    data class MethodUnsupported(val method: String) : WorkflowContinueOutcome

    /** Network/RPC error before or during continuation (no destructive RPC was sent if the pre-read failed). */
    data class Failed(val message: String?) : WorkflowContinueOutcome
}

/**
 * Safely continues an interrupted/stopped workflow task:
 * - For `REOPEN_ROUND` and `RETRIGGER_STEP` (which are not conflict-guarded on the host and would
 *   stop running downstream work if triggered on a stale card), re-reads `tasks.get` first and
 *   sends the RPC only when the interruption kind, step, and round are unchanged.
 * - For `RETRY_STEP`, treats a host `conflict` error as [WorkflowContinueOutcome.AlreadyContinued]
 *   instead of an error.
 */
suspend fun HostClient.continueInterruptedWorkflow(
    interruption: WorkflowTaskInterruption,
    hostVersion: String?,
    localeKey: String = "en",
    unsupportedMethods: Set<String> = emptySet(),
    note: String? = null,
    unlimited: Boolean = false,
    requestIdProvider: () -> String = { UUID.randomUUID().toString() },
): WorkflowContinueOutcome {
    val action = interruption.continueAction ?: return WorkflowContinueOutcome.MethodUnsupported("")
    val cleanNote = note?.trim()?.ifEmpty { null }

    if (action == WorkflowContinueAction.REOPEN_ROUND || action == WorkflowContinueAction.RETRIGGER_STEP) {
        val freshView = try {
            task(interruption.taskId)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            return WorkflowContinueOutcome.Failed(e.message)
        }
        val freshInterruption = resolveWorkflowTaskInterruption(
            summary = freshView.summary,
            view = freshView,
            hostVersion = hostVersion,
            localeKey = localeKey,
            unsupportedMethods = unsupportedMethods,
        )
        val unchanged = freshInterruption != null &&
            freshInterruption.kind == interruption.kind &&
            freshInterruption.stepId == interruption.stepId &&
            freshInterruption.roundId == interruption.roundId
        if (!unchanged) {
            return WorkflowContinueOutcome.AlreadyContinued(freshView)
        }
    }

    return try {
        val updated = when (action) {
            WorkflowContinueAction.RETRY_STEP -> retryStep(
                taskId = interruption.taskId,
                stepId = interruption.stepId,
                note = cleanNote,
            )
            WorkflowContinueAction.REOPEN_ROUND -> {
                val roundId = interruption.roundId
                    ?: return WorkflowContinueOutcome.Failed(null)
                reopenRound(
                    taskId = interruption.taskId,
                    roundId = roundId,
                    note = cleanNote,
                )
            }
            WorkflowContinueAction.RETRIGGER_STEP -> {
                val requestId = if (WorkflowHostCapabilities.supportsRetriggerRequestId(hostVersion)) {
                    requestIdProvider()
                } else {
                    null
                }
                retriggerStep(
                    taskId = interruption.taskId,
                    stepId = interruption.stepId,
                    text = cleanNote,
                    requestId = requestId,
                )
            }
            WorkflowContinueAction.EXTEND_CIRCUIT_BREAKER -> {
                if (unlimited) {
                    extendCircuitBreaker(
                        taskId = interruption.taskId,
                        unlimited = true,
                        note = cleanNote,
                    )
                } else if (interruption.circuitBreakerNeed?.reason == CircuitBreakerKind.MAX_DURATION) {
                    extendCircuitBreaker(
                        taskId = interruption.taskId,
                        addDurationMinutes = WorkflowHostCapabilities.DEFAULT_EXTEND_DURATION_MINUTES,
                        note = cleanNote,
                    )
                } else {
                    extendCircuitBreaker(
                        taskId = interruption.taskId,
                        addRounds = WorkflowHostCapabilities.DEFAULT_EXTEND_ROUNDS,
                        note = cleanNote,
                    )
                }
            }
        }
        WorkflowContinueOutcome.Continued(updated)
    } catch (e: CancellationException) {
        throw e
    } catch (e: HostRpcException) {
        when {
            e.isMethodUnavailable -> WorkflowContinueOutcome.MethodUnsupported(action.rpcMethod)
            action == WorkflowContinueAction.RETRY_STEP && e.code == "conflict" -> {
                val fresh = try {
                    task(interruption.taskId)
                } catch (ce: CancellationException) {
                    throw ce
                } catch (_: Throwable) {
                    null
                }
                WorkflowContinueOutcome.AlreadyContinued(fresh)
            }
            else -> WorkflowContinueOutcome.Failed(e.message)
        }
    } catch (e: Throwable) {
        WorkflowContinueOutcome.Failed(e.message)
    }
}

suspend fun HostClient.cancelTask(taskId: String): TaskView =
    call("tasks.cancel", buildJsonObject { put("taskId", taskId) })

suspend fun HostClient.deleteTask(taskId: String) {
    send("tasks.delete", buildJsonObject { put("taskId", taskId) })
}

/** What removing a worktree an ended task left on disk would lose. */
suspend fun HostClient.inspectTaskWorktree(taskId: String, lane: String): WorktreeInspection =
    call("tasks.inspectWorktree", buildJsonObject {
        put("taskId", taskId)
        put("lane", lane)
    })

/**
 * Removes a worktree an ended task left on disk; refused with `conflict` when it changed since
 * [inspected] was read.
 */
suspend fun HostClient.removeTaskWorktree(
    taskId: String,
    lane: String,
    inspected: WorktreeInspection,
): TaskWorktreeRemoved = call("tasks.removeWorktree", buildJsonObject {
    put("taskId", taskId)
    put("lane", lane)
    put("expected", inspected.expectedJson())
})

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
    pinScope: PinScope? = null,
    sidebarPins: Boolean = true,
    archived: Boolean? = null,
    unread: Boolean? = null,
): TaskView {
    if (pinScope != null && !sidebarPins) {
        throw HostRpcException("unsupported", "Host does not support task pinScope")
    }
    // Wire contract: pinScope is sent only together with pinned: true and only with sidebarPins.
    val wirePinScope = if (pinned == true && sidebarPins) pinScope else null
    return call("tasks.update", buildJsonObject {
        put("taskId", taskId)
        if (title != null) put("title", title)
        if (pinned != null) put("pinned", pinned)
        if (wirePinScope != null) put("pinScope", wirePinScope.rawValue)
        if (archived != null) put("archived", archived)
        if (unread != null) put("unread", unread)
    })
}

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
