package cn.sparkon.tutti.app

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.session.SessionTimelineItem
import cn.sparkon.tutti.ui.session.groupSessionTimeline
import cn.sparkon.tutti.ui.tasks.TaskScreenStateBackend
import cn.sparkon.tutti.ui.tasks.TaskScreenStateStore
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.Pace
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.Workflow
import sh.kettu.kit.model.WorkflowStep
import sh.kettu.kit.remote.KnownHost

class SessionWorkflowStateSyncTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
    }

    private fun testHost(channel: FixtureChannel): HostModel = HostModel(
        knownHost = KnownHost(
            name = "Desktop",
            publicKey = ByteArray(32) { 7 },
        ),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
    )

    private fun sessionSnapshotJson(
        sessionId: String = "sess-1",
        entries: JsonArray = buildJsonArray {
            add(
                buildJsonObject {
                    put("kind", "user")
                    put("id", "u1")
                    put("at", 1_000.0)
                    put(
                        "content",
                        buildJsonArray {
                            add(buildJsonObject { put("type", "text"); put("text", "Run workflow") })
                        },
                    )
                },
            )
            add(
                buildJsonObject {
                    put("kind", "tool")
                    put("id", "t1")
                    put("title", "suggest_workflow")
                    put("status", "completed")
                    put(
                        "structured",
                        buildJsonObject {
                            put("suggestion", buildJsonObject { put("id", "wfs-abcdefghijkl") })
                        },
                    )
                },
            )
        },
        seq: Int = 1,
    ): JsonObject = buildJsonObject {
        put(
            "session",
            buildJsonObject {
                put("id", sessionId)
                put("agentId", "claude-code")
                put("projectPath", "/work/app")
                put("status", "ready")
                put("title", "Main session")
                put("createdAt", 1_000.0)
                put("updatedAt", 2_000.0)
                put("origin", "user")
            },
        )
        put("entries", entries)
        put("seq", seq)
    }

    private fun suggestionJson(
        id: String = "wfs-abcdefghijkl",
        sessionId: String = "sess-1",
        answer: JsonObject,
        createdAt: Double = 1_100.0,
    ): JsonObject = buildJsonObject {
        put("id", id)
        put("sessionId", sessionId)
        put("purpose", "start")
        put("source", buildJsonObject { put("kind", "library"); put("workflowId", "wf-1") })
        put(
            "workflow",
            buildJsonObject {
                put("name", "Ship Flow")
                put(
                    "steps",
                    buildJsonArray {
                        add(buildJsonObject { put("id", "implement"); put("name", "Implement") })
                    },
                )
            },
        )
        put("task", "Implement fix")
        put("title", "Ship Flow")
        put("answer", answer)
        put("createdAt", createdAt)
    }

    private fun taskJson(
        id: String = "task-1",
        status: String = "running",
        end: String? = null,
        archivedAt: Double? = null,
        needsYou: Boolean = false,
        updatedAt: Double = 2_000.0,
    ): JsonObject = buildJsonObject {
        put("id", id)
        put("projectPath", "/work/app")
        put("title", "Ship Flow")
        put("workflowId", "wf-1")
        put("workflowName", "Ship Flow")
        put("status", status)
        if (end != null) put("end", end) else put("end", JsonNull)
        put("needsYou", needsYou)
        put("running", status == "running" && archivedAt == null)
        if (archivedAt != null) put("archivedAt", archivedAt) else put("archivedAt", JsonNull)
        put("createdAt", 1_200.0)
        put("updatedAt", updatedAt)
    }

    private fun baseChannel(
        tasksProvider: () -> JsonArray = { buildJsonArray {} },
        suggestionsProvider: suspend () -> JsonArray = { buildJsonArray {} },
        snapshotProvider: () -> JsonObject = { sessionSnapshotJson() },
    ): FixtureChannel = FixtureChannel()
        .handle("sessions.list") { buildJsonObject { put("sessions", buildJsonArray {}) } }
        .handle("projects.list") { buildJsonArray {} }
        .handle("projects.noProject") { buildJsonObject {} }
        .handle("agents.list") { buildJsonArray {} }
        .handle("agents.options") { buildJsonArray {} }
        .handle("tasks.list") { tasksProvider() }
        .handle("bots.list") { buildJsonObject { put("bots", buildJsonArray {}); put("requests", buildJsonArray {}); put("channels", buildJsonArray {}) } }
        .handle("providers.list") { buildJsonArray {} }
        .handle("agentProviders.listAll") { buildJsonObject {} }
        .handle("sessions.show") { buildJsonObject {} }
        .handle("sessions.watch") { buildJsonObject {} }
        .handle("sessions.unwatch") { buildJsonObject {} }
        .handle("browser.tabs") { buildJsonArray {} }
        .handle("sessions.open") { snapshotProvider() }
        .handle("sessions.snapshot") { snapshotProvider() }
        .handle("sessions.context") { buildJsonObject {} }
        .handle("workflows.suggestions") { suggestionsProvider() }

    @Test
    fun `closing and archiving a started workflow on desktop via task changed clears stale card from open session`() = runBlocking {
        val startedSuggestion = suggestionJson(
            answer = buildJsonObject {
                put("kind", "started")
                put("taskId", "task-1")
                put("items", buildJsonArray {})
            },
        )
        val channel = baseChannel(
            tasksProvider = { buildJsonArray { add(taskJson(id = "task-1", status = "running", archivedAt = null)) } },
            suggestionsProvider = { buildJsonArray { add(startedSuggestion) } },
        )
        val host = testHost(channel)
        host.refreshAll()

        val session = host.sessionModel("sess-1")
        session.open()

        assertNotNull(session.state.value.thread)
        assertEquals(1, session.state.value.suggestions.size)
        val beforeTimeline = groupSessionTimeline(session.state.value.entries, session.state.value.suggestions)
        assertTrue(beforeTimeline.any { it is SessionTimelineItem.WorkflowCard })

        // Desktop closes (cancels) and archives the workflow task without bumping updatedAt.
        channel.emitEvent(
            "task.changed",
            buildJsonObject {
                put("type", "task.changed")
                put(
                    "task",
                    taskJson(
                        id = "task-1",
                        status = "cancelled",
                        end = null,
                        archivedAt = 3_000.0,
                        updatedAt = 2_000.0,
                    ),
                )
            },
        )

        assertTrue(session.state.value.suggestions.isEmpty())
        assertTrue(session.state.value.pendingRequests.isEmpty())
        val afterTimeline = groupSessionTimeline(session.state.value.entries, session.state.value.suggestions)
        assertTrue(afterTimeline.none { it is SessionTimelineItem.WorkflowCard })
    }

    @Test
    fun `opening session after workflow was already closed and archived on desktop shows no stale workflow card`() = runBlocking {
        val startedSuggestion = suggestionJson(
            answer = buildJsonObject {
                put("kind", "started")
                put("taskId", "task-archived")
                put("items", buildJsonArray {})
            },
        )
        val channel = baseChannel(
            tasksProvider = {
                buildJsonArray {
                    add(
                        taskJson(
                            id = "task-archived",
                            status = "cancelled",
                            end = null,
                            archivedAt = 5_000.0,
                        ),
                    )
                }
            },
            suggestionsProvider = { buildJsonArray { add(startedSuggestion) } },
        )
        val host = testHost(channel)
        host.refreshAll()

        val session = host.sessionModel("sess-1")
        session.open()

        assertNotNull(session.state.value.thread)
        assertTrue(session.state.value.suggestions.isEmpty())
        assertTrue(session.state.value.pendingRequests.isEmpty())
    }

    @Test
    fun `deleting workflow via task removed or authoritative tasks list clears stale started workflow card`() = runBlocking {
        val startedSuggestion = suggestionJson(
            answer = buildJsonObject {
                put("kind", "started")
                put("taskId", "task-del")
                put("items", buildJsonArray {})
            },
        )
        var tasks: JsonArray = buildJsonArray { add(taskJson(id = "task-del", status = "running")) }
        val channel = baseChannel(
            tasksProvider = { tasks },
            suggestionsProvider = { buildJsonArray { add(startedSuggestion) } },
        )
        val host = testHost(channel)
        host.refreshAll()

        val session = host.sessionModel("sess-1")
        session.open()
        assertNotNull(session.state.value.thread)
        assertEquals(1, session.state.value.suggestions.size)

        // Live task.removed event immediately clears the stale workflow binding.
        channel.emitEvent(
            "task.removed",
            buildJsonObject {
                put("type", "task.removed")
                put("taskId", "task-del")
            },
        )
        assertTrue(session.state.value.suggestions.isEmpty())

        // Re-opening after reconnect when tasks.list no longer contains task-del stays clean.
        tasks = buildJsonArray {}
        host.refreshAll()
        session.onHostReconnected()
        assertTrue(session.state.value.suggestions.isEmpty())
    }

    @Test
    fun `waiting workflow suggestion passed by a subsequent user turn does not hijack RequestDock`() = runBlocking {
        val waitingSuggestion = suggestionJson(
            id = "wfs-abcdefghijkl",
            answer = buildJsonObject { put("kind", "waiting") },
            createdAt = 1_100.0,
        )
        val entriesWithFollowUp = buildJsonArray {
            add(
                buildJsonObject {
                    put("kind", "user")
                    put("id", "u1")
                    put("at", 1_000.0)
                    put("content", buildJsonArray { add(buildJsonObject { put("type", "text"); put("text", "Help") }) })
                },
            )
            add(
                buildJsonObject {
                    put("kind", "tool")
                    put("id", "t1")
                    put("title", "suggest_workflow")
                    put("status", "completed")
                    put("structured", buildJsonObject { put("suggestion", buildJsonObject { put("id", "wfs-abcdefghijkl") }) })
                },
            )
            add(
                buildJsonObject {
                    put("kind", "user")
                    put("id", "u2")
                    put("at", 2_000.0)
                    put("content", buildJsonArray { add(buildJsonObject { put("type", "text"); put("text", "Never mind, continue here") }) })
                },
            )
        }
        val channel = baseChannel(
            suggestionsProvider = { buildJsonArray { add(waitingSuggestion) } },
            snapshotProvider = { sessionSnapshotJson(entries = entriesWithFollowUp) },
        )
        val host = testHost(channel)
        val session = host.sessionModel("sess-1")
        session.open()

        assertNotNull(session.state.value.thread)
        assertTrue(session.state.value.suggestions.isEmpty())
        assertTrue(session.state.value.waitingRequests.isEmpty())
        assertTrue(session.state.value.pendingRequests.isEmpty())
    }

    @Test
    fun `stale in-flight workflow suggestions fetch cannot clobber a newer live revoke event`() = runBlocking {
        val staleWaiting = suggestionJson(
            id = "wfs-abcdefghijkl",
            answer = buildJsonObject { put("kind", "waiting") },
        )
        val revokedEvent = suggestionJson(
            id = "wfs-abcdefghijkl",
            answer = buildJsonObject {
                put("kind", "revoked")
                put("by", "user")
                put("at", 3_000.0)
            },
        )
        val fetchGate = CompletableDeferred<JsonArray>()
        val channel = baseChannel(
            suggestionsProvider = { fetchGate.await() },
        )
        val host = testHost(channel)
        val session = host.sessionModel("sess-1")
        session.open()

        // While workflows.suggestions is still in flight, host broadcasts live revoke event.
        channel.emitEvent(
            "workflows.suggestion",
            buildJsonObject {
                put("type", "workflows.suggestion")
                put("suggestion", revokedEvent)
            },
        )
        assertTrue(session.state.value.suggestions.isEmpty())

        // Stale RPC response returns the older waiting snapshot; it must NOT resurrect the card.
        fetchGate.complete(buildJsonArray { add(staleWaiting) })

        assertTrue(session.state.value.suggestions.isEmpty())
        assertTrue(session.state.value.pendingRequests.isEmpty())
    }

    @Test
    fun `onHostResumed refreshes workflow suggestions and releaseThreadIfIdle clears cached workflow state`() = runBlocking {
        var currentSuggestions: JsonArray = buildJsonArray {
            add(suggestionJson(answer = buildJsonObject { put("kind", "waiting") }))
        }
        val channel = baseChannel(
            suggestionsProvider = { currentSuggestions },
        )
        val host = testHost(channel)
        val session = host.sessionModel("sess-1")
        session.open()
        assertNotNull(session.state.value.thread)
        assertEquals(1, session.state.value.suggestions.size)

        // While app was backgrounded, desktop revoked the workflow suggestion.
        currentSuggestions = buildJsonArray {
            add(
                suggestionJson(
                    answer = buildJsonObject {
                        put("kind", "revoked")
                        put("by", "user")
                        put("at", 4_000.0)
                    },
                ),
            )
        }
        session.onHostResumed()
        assertTrue(session.state.value.suggestions.isEmpty())

        // Put back an active waiting card, then close & release idle thread memory.
        currentSuggestions = buildJsonArray {
            add(suggestionJson(answer = buildJsonObject { put("kind", "waiting") }))
        }
        session.onHostResumed()
        assertEquals(1, session.state.value.suggestions.size)

        session.close()
        assertTrue(session.releaseThreadIfIdle())
        assertTrue(session.state.value.suggestions.isEmpty())
    }

    @Test
    fun `RequestStore and TaskScreenStateStore evict stale cached TaskView on archive even when updatedAt is unchanged`() = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
        try {
            val runningSummary = TaskSummary(
                id = "task-1",
                projectPath = "/work/app",
                title = "Ship Flow",
                workflowId = "wf-1",
                workflowName = "Ship Flow",
                status = TaskStatus.RUNNING,
                needsYou = true,
                running = true,
                archivedAt = null,
                createdAt = 1_000.0,
                updatedAt = 2_000.0,
            )
            val taskView = TaskView(
                summary = runningSummary,
                text = "Implement fix",
                pace = Pace.BALANCED,
                workflow = Workflow(name = "Ship Flow", steps = listOf(WorkflowStep(id = "s1", name = "Step 1"))),
                workflowHash = "hash-1",
            )
            val channel = baseChannel().handle("tasks.get") {
                KettuJson.encodeToJsonElement<JsonElement>(KettuJson.encodeToJsonElement(taskView))
            }
            val host = testHost(channel)

            val requestStore = RequestStore(scope)
            requestStore.refreshTaskViews(listOf(Triple(host, "task-1", 2_000.0)))
            assertNotNull(requestStore.state.value.taskViewFor(host.id, "task-1"))

            val taskStateStore = TaskScreenStateStore(
                object : TaskScreenStateBackend {
                    override fun readDefaultViewMode(): String? = null
                    override fun writeDefaultViewMode(rawValue: String) = Unit
                    override fun readTaskViewModes(): Map<String, String> = emptyMap()
                    override fun writeTaskViewModes(modes: Map<String, String>) = Unit
                },
            )
            val taskRef = TaskRef(host.id, "task-1")
            taskStateStore.saveSnapshot(taskRef, taskView, emptyList())
            assertNotNull(taskStateStore.stateFor(taskRef)?.cachedView)

            // Desktop archive-only update sets archivedAt without modifying updatedAt.
            val archivedSummary = runningSummary.copy(archivedAt = 3_000.0)
            requestStore.onTaskChanged(host.id, archivedSummary)
            taskStateStore.syncTaskSummary(taskRef, archivedSummary)

            assertNull(requestStore.state.value.taskViewFor(host.id, "task-1"))
            assertNull(taskStateStore.stateFor(taskRef)?.cachedView)
        } finally {
            scope.cancel()
        }
    }
}
