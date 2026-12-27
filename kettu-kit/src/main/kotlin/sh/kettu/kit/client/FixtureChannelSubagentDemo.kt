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

private const val SECOND = 1_000.0
private const val MINUTE = 60 * SECOND
private const val PROJECT = "/Users/demo/Projects/habit-tracker"
private const val PARENT = "sess-agents-search"
private const val CHARTS = "sess-agents-charts"
private const val ASKS = "sess-agents-readme"

private fun json(text: String): JsonObject = KettuJson.parseToJsonElement(text.trimIndent()) as JsonObject

private fun levels(vararg names: String): String =
    names.joinToString { """{ "value": "${it.lowercase()}", "name": "$it" }""" }

private fun config(model: String, models: String, effort: String): String = """
    [
      { "id": "model", "name": "Model", "category": "model", "type": "select", "value": "$model", "choices": [$models] },
      { "id": "effort", "name": "Effort", "category": "thought_level", "type": "select", "value": "$effort",
        "choices": [${levels("Low", "Medium", "High", "Xhigh", "Max")}] }
    ]
"""

private val CLAUDE = config(
    model = "opus",
    models = """
        { "value": "opus", "modelId": "claude-opus-5-6", "name": "Opus 5.6" },
        { "value": "sonnet", "modelId": "claude-sonnet-5-6", "name": "Sonnet 5.6" },
        { "value": "haiku", "modelId": "claude-haiku-5-5", "name": "Haiku 5.5" }
    """,
    effort = "high",
)
private val CODEX = config("gpt-5.5", """{ "value": "gpt-5.5", "name": "GPT-5.5" }""", "high")
private val GEMINI = config("gemini-4-neon", """{ "value": "gemini-4-neon", "name": "Gemini 4 Neon" }""", "xhigh")

/** One session of the demo: its summary, what only its own view has, and its thread. */
private class DemoSession(val summary: JsonObject, val view: JsonObject, val entries: List<JsonObject>)

/** A session with sub-agents in every state, two accounts of one agent, and sub-sessions beside them. */
internal fun registerSubagentDemo(channel: FixtureChannel, nowMs: Double) {
    val sessions = LinkedHashMap<String, DemoSession>()

    fun add(
        id: String,
        title: String,
        agent: String = "claude-code",
        parent: String? = PARENT,
        origin: String = "subagent",
        status: String = "ready",
        ago: Double,
        took: Double? = null,
        tools: Int = 0,
        model: String? = null,
        effort: String? = null,
        used: Int? = null,
        size: Int = 1_000_000,
        ended: String = "end_turn",
        config: String = "[]",
        extra: String = "",
        prompt: String = title,
        tasks: String = "[]",
        more: List<JsonObject> = emptyList(),
    ) {
        val running = status != "ready" && status != "failed"
        val summary = json(
            """
            { "id": "$id", "agentId": "$agent", "projectPath": "$PROJECT", "title": "$title", "status": "$status",
              "attention": "${if (status == "awaiting_permission") "permission" else "none"}",
              "permissionCount": ${if (status == "awaiting_permission") 1 else 0},
              "createdAt": ${nowMs - ago}, "updatedAt": ${if (running) nowMs else nowMs - ago + (took ?: 0.0)},
              "origin": "$origin", "branch": "feat/search"
              ${parent?.let { """, "parentId": "$it"""" }.orEmpty()}
              ${if (running) """, "turnStartedAt": ${nowMs - ago}""" else """, "lastTurn": { "reason": "$ended", "endedAt": ${nowMs - ago + (took ?: 0.0)} }"""}
              $extra }
            """,
        )
        val view = json(
            """
            { "config": $config, "background": $tasks
              ${if (origin == "subagent") """, "subagent": { "canCancel": true, "stateKnown": true
                ${model?.let { """, "model": "$it"""" }.orEmpty()} ${effort?.let { """, "effort": "$it"""" }.orEmpty()} }""" else ""}
              ${if (used != null) """, "usage": { "used": $used, "size": $size,
                "cache": { "lastRequestAt": ${nowMs - 48 * SECOND}, "ttl": ${5 * MINUTE} } },
                "speed": { "last": { "tokens": 1204, "ms": 15400 },
                  "recent": [${listOf(52, 64, 46, 70, 58, 82, 44, 76, 66, 92, 70, 78).joinToString { """{ "rate": $it }""" }}],
                  "turn": { "tokens": 6100, "ms": 80000, "requests": 14 },
                  "session": { "tokens": 6100, "ms": 80000, "requests": 14 } }""" else ""} }
            """,
        )
        val entries = buildList {
            add(json("""{ "id": "$id-ask", "kind": "user", "content": [{ "kind": "text", "text": "$prompt" }], "at": ${nowMs - ago} }"""))
            repeat(tools) { at ->
                add(
                    json(
                        """{ "id": "$id-tool-$at", "kind": "tool", "title": "Read src/pages/list-$at.tsx", "toolKind": "read",
                             "status": "completed", "locations": [{ "path": "src/pages/list-$at.tsx" }] }""",
                    ),
                )
            }
            if (used != null) {
                add(
                    json(
                        """{ "id": "$id-says", "kind": "agent", "streaming": false, "at": ${nowMs - ago + SECOND},
                             "markdown": "Every page is a file in `src/pages`, and `router.ts` has the routes." }""",
                    ),
                )
            }
            addAll(more)
            if (took != null) add(json("""{ "id": "$id-end", "kind": "turn_end", "stopReason": "$ended", "durationMs": $took }"""))
        }
        sessions[id] = DemoSession(summary, view, entries)
    }

    val asked = json(
        """
        { "id": "tool-agents-build", "kind": "tool", "title": "Run pnpm build", "toolKind": "execute", "status": "pending",
          "rawInput": "pnpm build",
          "permission": { "requestId": "req-agents-build", "risk": "safe", "options": [
            { "id": "allow", "name": "Allow once", "kind": "allow_once" }, { "id": "deny", "name": "Deny", "kind": "reject_once" } ] } }
        """,
    )
    val children = listOf(
        "sess-agents-plan", "sess-agents-review", ASKS, "sess-agents-compare", "sess-agents-tests", "sess-agents-routes",
        "sess-agents-new", "sess-agents-local",
    )
    add(
        PARENT, "Build the search page", parent = null, origin = "user", status = "running", ago = 3 * MINUTE,
        config = CLAUDE, used = 180_000,
        prompt = "Build a search page that finds habits by name and tag. Look at the code first.",
        tasks = """[
            { "id": "task-dev", "kind": "shell", "title": "pnpm dev", "command": "pnpm dev", "status": "running", "startedAt": ${nowMs - 12 * MINUTE} },
            { "id": "task-lint", "kind": "shell", "title": "pnpm lint --fix src", "command": "pnpm lint --fix src",
              "status": "completed", "startedAt": ${nowMs - 9 * MINUTE}, "endedAt": ${nowMs - 9 * MINUTE + 3 * SECOND} }
        ]""",
        more = children.map { json("""{ "id": "card-$it", "kind": "subagent", "sessionId": "$it" }""") },
    )
    add("sess-agents-plan", "Plan the search page", status = "running", ago = 130 * SECOND, tools = 14, model = "claude-opus-5-6", effort = "xhigh", used = 29_500)
    add("sess-agents-review", "Review the helpers", agent = "claude-code~work", status = "running", ago = 108 * SECOND, tools = 9, model = "claude-sonnet-5-6", effort = "low", used = 41_200)
    add(ASKS, "Check the README examples", status = "awaiting_permission", ago = 81 * SECOND, tools = 5, model = "claude-haiku-5-5-20251001", effort = "medium", used = 18_200, size = 200_000, more = listOf(asked))
    add("sess-agents-compare", "Compare the old endpoint", ago = 2 * MINUTE, took = 48 * SECOND, tools = 11, model = "claude-haiku-5-5", effort = "medium", used = 24_600, size = 200_000)
    add("sess-agents-tests", "Look for tests of empty lists", status = "failed", ago = 3 * MINUTE, took = 64 * SECOND, tools = 5, model = "claude-sonnet-5-6", effort = "low", used = 31_000, ended = "failed")
    add("sess-agents-routes", "List the routes", ago = 4 * MINUTE, took = 130 * SECOND, tools = 8, model = "claude-opus-5-6", effort = "xhigh", used = 52_000, ended = "cancelled")
    add("sess-agents-new", "Sketch the empty state", status = "running", ago = 3 * SECOND, model = "claude-opus-5-6", effort = "xhigh")
    add("sess-agents-local", "Read the changelog", agent = "opencode", status = "running", ago = 40 * SECOND, tools = 4, used = 12_100, size = 200_000)
    add("sess-agents-dates", "Find where dates are used", ago = 5 * MINUTE, took = 39 * SECOND, tools = 7, model = "claude-haiku-5-5", used = 15_000, size = 200_000)
    add("sess-agents-nested", "Count the API calls", parent = "sess-agents-plan", status = "running", ago = 20 * SECOND, tools = 2, model = "claude-haiku-5-5", effort = "low", used = 9_000, size = 200_000)
    add("sess-agents-old", "An archived one", status = "running", ago = 9 * MINUTE, extra = """, "archivedAt": $nowMs""")
    add("sess-agents-csv", "Add CSV to the export", agent = "codex", origin = "user", status = "running", ago = 185 * SECOND, config = CODEX, used = 22_000)
    add("sess-agents-empty", "Compare two empty states", agent = "antigravity", origin = "user", ago = 6 * MINUTE, took = 72 * SECOND, config = GEMINI, used = 22_000)
    add(
        CHARTS, "Upgrade the chart library", agent = "codex", parent = null, origin = "user", status = "running", ago = 27 * MINUTE,
        config = CODEX, used = 90_000, size = 272_000,
        more = listOf(json("""{ "id": "card-export", "kind": "subagent", "sessionId": "sess-agents-export" }"""),
            json("""{ "id": "card-colors", "kind": "subagent", "sessionId": "sess-agents-colors" }""")),
    )
    add("sess-agents-export", "Check the export formats", agent = "codex", parent = CHARTS, status = "running", ago = 26 * MINUTE + 8 * SECOND, tools = 143, model = "gpt-5.5", effort = "high", used = 247_000, size = 272_000)

    add("sess-agents-colors", "Compare the dark colors", agent = "opencode", parent = CHARTS, ago = 80 * MINUTE, took = 72 * MINUTE, tools = 128, model = "openrouter/qwen4-coder-480b", effort = "high", used = 641_000)

    // Enough of them to scroll.
    add("sess-agents-many", "Check every page", parent = null, origin = "user", ago = 95 * MINUTE, took = 90 * MINUTE, config = CLAUDE, used = 60_000)
    repeat(40) { at ->
        add(
            "sess-agents-page-$at", "Check page ${at + 1}", parent = "sess-agents-many", status = "running", ago = (at + 1) * 47 * SECOND,
            tools = at % 9 + 1, model = "claude-haiku-5-5", effort = "low", used = 9_000 + at * 700, size = 200_000,
        )
    }

    channel.wrap("projects.list") { _, next ->
        val own = json("""{ "path": "$PROJECT", "name": "habit-tracker", "missing": false, "lastOpenedAt": $nowMs }""")
        JsonArray(listOf(own) + (next() as JsonArray))
    }
    channel.wrap("agents.list") { _, next ->
        val listed = (next() as JsonArray).map { it as JsonObject }
        val claude = listed.first { it.str("id") == "claude-code" }
        val work = mapOf("id" to "claude-code~work", "name" to "Claude Code (Work)", "color" to "violet")
        JsonArray(
            listed.map { if (it === claude) JsonObject(it + ("color" to JsonPrimitive("green"))) else it } +
                JsonObject(claude + work.mapValues { JsonPrimitive(it.value) }) +
                json("""{ "id": "opencode", "name": "OpenCode", "state": "ready" }"""),
        )
    }
    channel.wrap("sessions.list") { _, next -> JsonArray(sessions.values.map { it.summary } + (next() as JsonArray)) }

    fun snapshot(session: DemoSession, from: Int): JsonObject = buildJsonObject {
        val start = from.coerceIn(0, session.entries.size)
        put("session", JsonObject(session.summary + session.view))
        put("entries", JsonArray(session.entries.drop(start)))
        put("seq", session.entries.size)
        if (start > 0) put("older", start)
    }
    channel.wrap("sessions.open") { params, next -> sessions[params.str("sessionId")]?.let { snapshot(it, 0) } ?: next() }
    channel.wrap("sessions.snapshot") { params, next ->
        sessions[params.str("sessionId")]?.let { snapshot(it, params["from"]?.jsonPrimitive?.intOrNull ?: 0) } ?: next()
    }
    channel.wrap("sessions.requests") { params, next ->
        if (params.str("sessionId") != ASKS) return@wrap next()
        buildJsonObject {
            put("entries", JsonArray(listOf(asked)))
            put("askedAt", buildJsonObject { put("tool-agents-build", nowMs - 20 * SECOND) })
        }
    }
    channel.wrap("sessions.modelRequestsOverview") { params, next ->
        val session = sessions[params.str("sessionId")] ?: return@wrap next()
        json("""{ "source": "claude", "requests": ${session.entries.count { it.str("kind") == "tool" }} }""")
    }
}

/** Answers [method] with [block], which can ask what answered it before. */
private fun FixtureChannel.wrap(
    method: String,
    block: suspend (params: JsonObject, next: suspend () -> JsonElement?) -> JsonElement?,
) {
    val before = handler(method)
    handle(method) { params -> block(params) { before?.invoke(params) ?: JsonNull } }
}
