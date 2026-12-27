package sh.kettu.kit.client

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str

private const val WF_SECOND = 1_000.0
private const val WF_MINUTE = 60 * WF_SECOND
private const val WF_PROJECT = "/Users/demo/Projects/KettuApp"
private const val WF_TASK_ID = "task-demo-workflow-interrupted"
private const val WF_ORIGIN_ID = "sess-wf-origin"
private const val WF_DESIGN_ID = "sess-wf-design"
private const val WF_API_R1_ID = "sess-wf-api-r1"
private const val WF_API_R2_ID = "sess-wf-api-r2"
private const val WF_UI_ID = "sess-wf-ui"
private const val WF_Q_TASK_ID = "task-demo-workflow-question"
private const val WF_Q_SESSION_ID = "sess-wf-question"
private const val WF_Q_TEXT = "Should we keep the existing bottom bar height on compact phones, or collapse labels when font scale exceeds 1.5x?"

private fun wfJson(text: String): JsonObject =
    KettuJson.parseToJsonElement(text.trimIndent()) as JsonObject

/**
 * Registers an interactive interrupted workflow task on the offline demo host (with origin session,
 * completed design step, multi-round stuck backend step, and live running parallel UI step) so
 * mobile tree expansion, interrupted-task recovery, and live round duration can be exercised offline.
 */
internal fun registerWorkflowDemo(channel: FixtureChannel, nowMs: Double) {
    val lock = Any()
    var apiResumed = false

    val originSummary = wfJson(
        """
        {
          "id": "$WF_ORIGIN_ID",
          "agentId": "claude-code",
          "projectPath": "$WF_PROJECT",
          "title": "Build mobile workflow recovery",
          "status": "ready",
          "attention": "none",
          "permissionCount": 0,
          "origin": "user",
          "branch": "feat/workflow-recovery",
          "createdAt": ${nowMs - 25 * WF_MINUTE},
          "updatedAt": ${nowMs - 4 * WF_MINUTE},
          "lastTurn": { "reason": "end_turn", "endedAt": ${nowMs - 22 * WF_MINUTE} }
        }
        """,
    )

    fun stepSessionSummaries(): List<JsonObject> {
        val apiStatus = if (apiResumed) "running" else "ready"
        val apiLastTurn = if (apiResumed) {
            ""","turnStartedAt": ${nowMs - 3 * WF_SECOND}"""
        } else {
            ""","lastTurn": { "reason": "failed", "endedAt": ${nowMs - 4 * WF_MINUTE}, "error": "Stopped before reporting outcome" }"""
        }
        return listOf(
            wfJson(
                """
                {
                  "id": "$WF_DESIGN_ID",
                  "agentId": "claude-code",
                  "projectPath": "$WF_PROJECT",
                  "title": "01 Design · Spec tree & banners",
                  "status": "ready",
                  "attention": "none",
                  "permissionCount": 0,
                  "origin": "task",
                  "task": { "taskId": "$WF_TASK_ID", "stepId": "design", "roundId": "rnd-design-1" },
                  "branch": "feat/workflow-recovery",
                  "createdAt": ${nowMs - 21 * WF_MINUTE},
                  "updatedAt": ${nowMs - 14 * WF_MINUTE},
                  "lastTurn": { "reason": "end_turn", "endedAt": ${nowMs - 14 * WF_MINUTE} }
                }
                """,
            ),
            wfJson(
                """
                {
                  "id": "$WF_API_R1_ID",
                  "agentId": "codex",
                  "projectPath": "$WF_PROJECT",
                  "title": "02 Backend API · Initial RPC schema",
                  "status": "ready",
                  "attention": "none",
                  "permissionCount": 0,
                  "origin": "task",
                  "task": { "taskId": "$WF_TASK_ID", "stepId": "backend", "roundId": "rnd-api-1" },
                  "branch": "feat/workflow-recovery-backend",
                  "createdAt": ${nowMs - 13 * WF_MINUTE},
                  "updatedAt": ${nowMs - 8 * WF_MINUTE},
                  "lastTurn": { "reason": "end_turn", "endedAt": ${nowMs - 8 * WF_MINUTE} }
                }
                """,
            ),
            wfJson(
                """
                {
                  "id": "$WF_API_R2_ID",
                  "agentId": "codex",
                  "projectPath": "$WF_PROJECT",
                  "title": "02 Backend API · Wire recovery endpoints",
                  "status": "$apiStatus",
                  "attention": "none",
                  "permissionCount": 0,
                  "origin": "task",
                  "task": { "taskId": "$WF_TASK_ID", "stepId": "backend", "roundId": "rnd-api-2" },
                  "branch": "feat/workflow-recovery-backend",
                  "createdAt": ${nowMs - 7 * WF_MINUTE},
                  "updatedAt": ${if (apiResumed) nowMs else nowMs - 4 * WF_MINUTE}
                  $apiLastTurn
                }
                """,
            ),
            wfJson(
                """
                {
                  "id": "$WF_UI_ID",
                  "agentId": "claude-code",
                  "projectPath": "$WF_PROJECT",
                  "title": "03 Mobile UI · Expandable tree rows",
                  "status": "running",
                  "attention": "none",
                  "permissionCount": 0,
                  "origin": "task",
                  "task": { "taskId": "$WF_TASK_ID", "stepId": "mobile", "roundId": "rnd-ui-1" },
                  "branch": "feat/workflow-recovery-mobile",
                  "createdAt": ${nowMs - 6 * WF_MINUTE},
                  "updatedAt": $nowMs,
                  "turnStartedAt": ${nowMs - 45 * WF_SECOND}
                }
                """,
            ),
        )
    }

    fun taskSummaryJson(): JsonObject {
        val apiState = if (apiResumed) "running" else "error"
        return wfJson(
            """
            {
              "id": "$WF_TASK_ID",
              "projectPath": "$WF_PROJECT",
              "title": "Ship mobile workflow recovery",
              "workflowId": "wf-feature-parallel",
              "workflowName": "Parallel Feature Flow",
              "status": "running",
              "end": null,
              "steps": [
                {
                  "id": "design",
                  "name": "Design",
                  "state": "done",
                  "rounds": 1,
                  "agentId": "claude-code",
                  "sessionId": "$WF_DESIGN_ID",
                  "startedAt": ${nowMs - 21 * WF_MINUTE},
                  "endedAt": ${nowMs - 14 * WF_MINUTE}
                },
                {
                  "id": "backend",
                  "name": "Backend API",
                  "state": "$apiState",
                  "rounds": 2,
                  "agentId": "codex",
                  "sessionId": "$WF_API_R2_ID",
                  "roundSessions": [
                    { "roundId": "rnd-api-1", "n": 1, "sessionId": "$WF_API_R1_ID", "agentId": "codex" },
                    { "roundId": "rnd-api-2", "n": 2, "sessionId": "$WF_API_R2_ID", "agentId": "codex" }
                  ],
                  "startedAt": ${nowMs - 13 * WF_MINUTE},
                  "endedAt": null
                },
                {
                  "id": "mobile",
                  "name": "Mobile UI",
                  "state": "running",
                  "rounds": 1,
                  "agentId": "claude-code",
                  "sessionId": "$WF_UI_ID",
                  "startedAt": ${nowMs - 45 * WF_SECOND},
                  "endedAt": null
                }
              ],
              "at": 2,
              "needsYou": ${!apiResumed},
              "error": ${!apiResumed},
              "running": true,
              "branch": "feat/workflow-recovery",
              "worktreePath": "$WF_PROJECT/.kettu-worktrees/workflow-recovery",
              "agents": ["claude-code", "codex"],
              "pinnedAt": null,
              "archivedAt": null,
              "unread": false,
              "createdAt": ${nowMs - 22 * WF_MINUTE},
              "updatedAt": ${nowMs - 45 * WF_SECOND},
              "from": { "sessionId": "$WF_ORIGIN_ID" }
            }
            """,
        )
    }

    fun taskViewJson(): JsonObject {
        val summary = taskSummaryJson()
        val apiRoundState = if (apiResumed) "working" else "stuck"
        val apiStuck = if (apiResumed) "null" else """{ "reason": "no_report", "detail": "Session stopped before calling report_step." }"""
        val needsJson = if (apiResumed) {
            "[]"
        } else {
            """[
              {
                "kind": "stuck",
                "stepId": "backend",
                "roundId": "rnd-api-2",
                "reason": "no_report",
                "detail": "Session stopped before calling report_step."
              }
            ]"""
        }
        val extra = wfJson(
            """
            {
              "text": "Allow expanding workflow task sessions on mobile and resuming an interrupted task from the stopped step.",
              "pace": "balanced",
              "workflowHash": "demo-wf-hash-01",
              "workflow": {
                "id": "wf-feature-parallel",
                "name": "Parallel Feature Flow",
                "description": "Design then run backend and mobile steps in parallel.",
                "start": "design",
                "sendBackLimit": 3,
                "steps": [
                  {
                    "id": "design",
                    "name": "Design",
                    "by": "agent",
                    "prompt": "Draft the architecture and edge cases.",
                    "outcomes": [{ "name": "Done", "to": ["backend", "mobile"] }]
                  },
                  {
                    "id": "backend",
                    "name": "Backend API",
                    "by": "agent",
                    "prompt": "Implement recovery endpoints and protocol tests.",
                    "outcomes": [{ "name": "Done", "end": "done" }]
                  },
                  {
                    "id": "mobile",
                    "name": "Mobile UI",
                    "by": "agent",
                    "prompt": "Implement expandable tree rows and interrupted banners.",
                    "outcomes": [{ "name": "Done", "end": "done" }]
                  }
                ]
              },
              "pins": {},
              "notes": [],
              "rounds": [
                {
                  "id": "rnd-design-1",
                  "stepId": "design",
                  "n": 1,
                  "state": "done",
                  "by": { "agentId": "claude-code" },
                  "pickedBy": { "kind": "first" },
                  "sessionId": "$WF_DESIGN_ID",
                  "branch": "feat/workflow-recovery",
                  "queuedAt": ${nowMs - 21 * WF_MINUTE},
                  "startedAt": ${nowMs - 21 * WF_MINUTE},
                  "endedAt": ${nowMs - 14 * WF_MINUTE},
                  "outcome": "Done",
                  "note": "Design spec ready for parallel backend and mobile work."
                },
                {
                  "id": "rnd-api-1",
                  "stepId": "backend",
                  "n": 1,
                  "state": "stopped",
                  "by": { "agentId": "codex" },
                  "pickedBy": { "kind": "agent", "stepId": "design", "roundId": "rnd-design-1", "agentId": "codex" },
                  "sessionId": "$WF_API_R1_ID",
                  "branch": "feat/workflow-recovery-backend",
                  "queuedAt": ${nowMs - 13 * WF_MINUTE},
                  "startedAt": ${nowMs - 13 * WF_MINUTE},
                  "endedAt": ${nowMs - 8 * WF_MINUTE}
                },
                {
                  "id": "rnd-api-2",
                  "stepId": "backend",
                  "n": 2,
                  "state": "$apiRoundState",
                  "by": { "agentId": "codex" },
                  "pickedBy": { "kind": "previous", "roundId": "rnd-api-1" },
                  "sessionId": "$WF_API_R2_ID",
                  "branch": "feat/workflow-recovery-backend",
                  "queuedAt": ${nowMs - 7 * WF_MINUTE},
                  "startedAt": ${nowMs - 7 * WF_MINUTE},
                  "endedAt": ${if (apiResumed) "null" else "${nowMs - 4 * WF_MINUTE}"},
                  "stuck": $apiStuck
                },
                {
                  "id": "rnd-ui-1",
                  "stepId": "mobile",
                  "n": 1,
                  "state": "working",
                  "by": { "agentId": "claude-code" },
                  "pickedBy": { "kind": "agent", "stepId": "design", "roundId": "rnd-design-1", "agentId": "claude-code" },
                  "sessionId": "$WF_UI_ID",
                  "branch": "feat/workflow-recovery-mobile",
                  "queuedAt": ${nowMs - 45 * WF_SECOND},
                  "startedAt": ${nowMs - 45 * WF_SECOND},
                  "endedAt": null
                }
              ],
              "waiting": [],
              "arrows": [
                { "from": "design", "outcome": "Done", "to": ["backend", "mobile"], "back": false, "taken": 1 }
              ],
              "needs": $needsJson,
              "from": { "sessionId": "$WF_ORIGIN_ID" }
            }
            """,
        )
        return JsonObject(summary + extra)
    }

    val threadEntriesBySession: Map<String, List<JsonObject>> = mapOf(
        WF_ORIGIN_ID to listOf(
            wfJson("""{ "id": "wf-o1", "kind": "user", "content": [{ "type": "text", "text": "Run the parallel feature workflow to ship mobile workflow recovery." }], "at": ${nowMs - 25 * WF_MINUTE} }"""),
            wfJson("""{ "id": "wf-o2", "kind": "agent", "markdown": "Started **Parallel Feature Flow** (`Ship mobile workflow recovery`). Design finished, and Backend API + Mobile UI branched in parallel.", "streaming": false, "at": ${nowMs - 22 * WF_MINUTE} }"""),
            wfJson("""{ "id": "wf-o3", "kind": "turn_end", "stopReason": "end_turn", "durationMs": 4200.0 }"""),
        ),
        WF_DESIGN_ID to listOf(
            wfJson("""{ "id": "wf-d1", "kind": "user", "content": [{ "type": "text", "text": "Draft the architecture for mobile workflow tree expansion and recovery." }], "at": ${nowMs - 21 * WF_MINUTE} }"""),
            wfJson("""{ "id": "wf-d2", "kind": "agent", "markdown": "Outlined the tree expansion contract and host capability checks, then handed off to Backend API and Mobile UI.", "streaming": false, "at": ${nowMs - 14 * WF_MINUTE} }"""),
            wfJson("""{ "id": "wf-d3", "kind": "turn_end", "stopReason": "end_turn", "durationMs": 9500.0 }"""),
        ),
        WF_API_R1_ID to listOf(
            wfJson("""{ "id": "wf-a1", "kind": "user", "content": [{ "type": "text", "text": "Define the initial RPC schema for workflow step recovery." }], "at": ${nowMs - 13 * WF_MINUTE} }"""),
            wfJson("""{ "id": "wf-a2", "kind": "agent", "markdown": "Drafted initial schema for `tasks.retry` and `tasks.retriggerStep`.", "streaming": false, "at": ${nowMs - 8 * WF_MINUTE} }"""),
        ),
        WF_API_R2_ID to listOf(
            wfJson("""{ "id": "wf-b1", "kind": "user", "content": [{ "type": "text", "text": "Wire the recovery endpoints and report step completion." }], "at": ${nowMs - 7 * WF_MINUTE} }"""),
            wfJson("""{ "id": "wf-b2", "kind": "agent", "markdown": "Implemented the recovery handlers and ran protocol checks, then the turn stopped before calling `report_step`.", "streaming": false, "at": ${nowMs - 4 * WF_MINUTE} }"""),
            wfJson("""{ "id": "wf-b3", "kind": "turn_end", "stopReason": "end_turn", "durationMs": 12400.0 }"""),
        ),
        WF_UI_ID to listOf(
            wfJson("""{ "id": "wf-u1", "kind": "user", "content": [{ "type": "text", "text": "Build expandable workflow task rows and interrupted recovery banners." }], "at": ${nowMs - 45 * WF_SECOND} }"""),
            wfJson("""{ "id": "wf-u2", "kind": "agent", "markdown": "Wiring expandable child rows across Home tree, Pinned, and Project pages…", "streaming": true, "at": ${nowMs - 15 * WF_SECOND} }"""),
        ),
        WF_Q_SESSION_ID to listOf(
            wfJson("""{ "id": "wf-q1", "kind": "user", "content": [{ "type": "text", "text": "Review compact phone bottom bar spacing and font scaling." }], "at": ${nowMs - 5 * WF_MINUTE} }"""),
            wfJson("""{ "id": "wf-q2", "kind": "agent", "markdown": "I checked the compact phone widths across light and dark modes. Before updating the layout tokens, I need one product call from you.", "streaming": false, "at": ${nowMs - 2 * WF_MINUTE} }"""),
            wfJson(
                """
                {
                  "id": "wf-q3",
                  "kind": "tool",
                  "title": "mcp__kettu__report_step",
                  "toolKind": "other",
                  "status": "completed",
                  "rawInput": "{\"waiting_for_user\":\"$WF_Q_TEXT\"}",
                  "structured": {
                    "accepted": true,
                    "checks": [{ "check": "step_open", "ok": true }],
                    "next": { "kind": "user" }
                  }
                }
                """,
            ),
            wfJson("""{ "id": "wf-q4", "kind": "turn_end", "stopReason": "end_turn", "durationMs": 5400.0 }"""),
        ),
    )

    val questionSessionSummary = wfJson(
        """
        {
          "id": "$WF_Q_SESSION_ID",
          "agentId": "claude-code",
          "projectPath": "$WF_PROJECT",
          "title": "Design Review · Compact bottom bar",
          "status": "ready",
          "attention": "none",
          "permissionCount": 0,
          "origin": "task",
          "task": { "taskId": "$WF_Q_TASK_ID", "stepId": "design-review", "roundId": "rnd-q-1" },
          "branch": "feat/compact-bar",
          "createdAt": ${nowMs - 5 * WF_MINUTE},
          "updatedAt": ${nowMs - 20 * WF_SECOND},
          "lastTurn": { "reason": "end_turn", "endedAt": ${nowMs - 20 * WF_SECOND} }
        }
        """,
    )

    val questionTaskSummary = wfJson(
        """
        {
          "id": "$WF_Q_TASK_ID",
          "projectPath": "$WF_PROJECT",
          "title": "Refine compact bottom bar layout",
          "workflowId": "wf-design-review",
          "workflowName": "UI Polish Flow",
          "status": "running",
          "end": null,
          "steps": [
            {
              "id": "design-review",
              "name": "Design Review",
              "state": "needs_you",
              "question": "$WF_Q_TEXT",
              "rounds": 1,
              "agentId": "claude-code",
              "sessionId": "$WF_Q_SESSION_ID",
              "startedAt": ${nowMs - 5 * WF_MINUTE},
              "endedAt": null
            },
            {
              "id": "implement",
              "name": "Implement",
              "state": "not_reached",
              "rounds": 0
            }
          ],
          "at": 1,
          "needsYou": true,
          "needKinds": ["question"],
          "error": false,
          "running": false,
          "branch": "feat/compact-bar",
          "agents": ["claude-code"],
          "pinnedAt": null,
          "archivedAt": null,
          "unread": false,
          "createdAt": ${nowMs - 6 * WF_MINUTE},
          "updatedAt": ${nowMs - 20 * WF_SECOND}
        }
        """,
    )

    val questionTaskView = JsonObject(
        questionTaskSummary + wfJson(
            """
            {
              "text": "Audit compact phone bottom bar height and label behavior at large font scales.",
              "pace": "balanced",
              "workflowHash": "demo-wf-q-hash-01",
              "workflow": {
                "name": "UI Polish Flow",
                "description": "Design review followed by implementation.",
                "sendBackLimit": 3,
                "steps": [
                  {
                    "id": "design-review",
                    "name": "Design Review",
                    "by": "agent",
                    "prompt": "Check compact layout and ask the user if a product trade-off comes up.",
                    "outcomes": [{ "name": "Done", "to": ["implement"] }]
                  },
                  {
                    "id": "implement",
                    "name": "Implement",
                    "by": "agent",
                    "prompt": "Apply the approved layout changes.",
                    "outcomes": [{ "name": "Done", "end": "done" }]
                  }
                ]
              },
              "pins": {},
              "notes": [],
              "rounds": [
                {
                  "id": "rnd-q-1",
                  "stepId": "design-review",
                  "n": 1,
                  "state": "working",
                  "by": { "agentId": "claude-code" },
                  "pickedBy": { "kind": "first" },
                  "sessionId": "$WF_Q_SESSION_ID",
                  "branch": "feat/compact-bar",
                  "queuedAt": ${nowMs - 5 * WF_MINUTE},
                  "startedAt": ${nowMs - 5 * WF_MINUTE},
                  "endedAt": null,
                  "asking": true,
                  "awaitingUser": true,
                  "question": "$WF_Q_TEXT"
                }
              ],
              "waiting": [],
              "arrows": [],
              "needs": [
                {
                  "kind": "asking",
                  "stepId": "design-review",
                  "roundId": "rnd-q-1",
                  "sessionId": "$WF_Q_SESSION_ID",
                  "question": "$WF_Q_TEXT"
                }
              ]
            }
            """,
        ),
    )

    fun snapshotFor(sid: String, from: Int): JsonObject? {
        val entries = threadEntriesBySession[sid] ?: return null
        val summary = when (sid) {
            WF_ORIGIN_ID -> originSummary
            WF_Q_SESSION_ID -> questionSessionSummary
            else -> stepSessionSummaries().firstOrNull { it.str("id") == sid } ?: return null
        }
        val start = from.coerceIn(0, entries.size)
        return buildJsonObject {
            put("session", JsonObject(summary + mapOf("config" to JsonArray(emptyList()))))
            put("entries", JsonArray(entries.drop(start)))
            put("seq", entries.size)
            if (start > 0) put("older", start)
            if (sid == WF_UI_ID || (sid == WF_API_R2_ID && apiResumed)) {
                put("hostNow", nowMs)
            }
        }
    }

    // Demo host runs a modern version so workflow recovery capabilities match current computers.
    channel.wrapWf("host.info") { _, next ->
        val base = next() as? JsonObject ?: return@wrapWf next()
        JsonObject(base + ("version" to JsonPrimitive("0.1.104")))
    }
    channel.wrapWf("sessions.list") { _, next ->
        val existing = (next() as? JsonArray).orEmpty()
        JsonArray(listOf(originSummary) + existing)
    }
    channel.wrapWf("tasks.list") { _, next ->
        val existing = (next() as? JsonArray).orEmpty()
        val own = synchronized(lock) { taskSummaryJson() }
        JsonArray(listOf(questionTaskSummary, own) + existing)
    }
    channel.wrapWf("tasks.get") { params, next ->
        when (params.str("taskId")) {
            WF_TASK_ID -> synchronized(lock) { taskViewJson() }
            WF_Q_TASK_ID -> questionTaskView
            else -> next()
        }
    }
    channel.wrapWf("tasks.sessions") { params, next ->
        when (params.str("taskId")) {
            WF_TASK_ID -> synchronized(lock) { JsonArray(stepSessionSummaries()) }
            WF_Q_TASK_ID -> JsonArray(listOf(questionSessionSummary))
            else -> next()
        }
    }
    val resumeHandler: suspend (JsonObject, suspend () -> JsonElement?) -> JsonElement? = { params, next ->
        if (params.str("taskId") == WF_TASK_ID) {
            val view = synchronized(lock) {
                apiResumed = true
                taskViewJson()
            }
            channel.tryEmitEvent("task.changed", buildJsonObject { put("task", synchronized(lock) { taskSummaryJson() }) })
            view
        } else {
            next()
        }
    }
    channel.wrapWf("tasks.retry", resumeHandler)
    channel.wrapWf("tasks.reopenRound", resumeHandler)
    channel.wrapWf("tasks.retriggerStep", resumeHandler)
    channel.wrapWf("sessions.open") { params, next ->
        val sid = params.str("sessionId") ?: return@wrapWf next()
        synchronized(lock) { snapshotFor(sid, 0) } ?: next()
    }
    channel.wrapWf("sessions.snapshot") { params, next ->
        val sid = params.str("sessionId") ?: return@wrapWf next()
        val from = params["from"]?.jsonPrimitive?.intOrNull ?: 0
        synchronized(lock) { snapshotFor(sid, from) } ?: next()
    }
}

private fun FixtureChannel.wrapWf(
    method: String,
    block: suspend (params: JsonObject, next: suspend () -> JsonElement?) -> JsonElement?,
) {
    val before = handler(method)
    handle(method) { params -> block(params) { before?.invoke(params) ?: JsonNull } }
}
