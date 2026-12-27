package cn.sparkon.tutti.ui.requests

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.RequestStore
import cn.sparkon.tutti.app.WaitingRequestEntry
import cn.sparkon.tutti.app.answerKey
import cn.sparkon.tutti.app.isRequestGone
import cn.sparkon.tutti.testing.withComposition
import cn.sparkon.tutti.ui.common.ANSWER_PAUSE_MS
import cn.sparkon.tutti.ui.common.ANSWER_PAUSE_OPEN_MS
import cn.sparkon.tutti.ui.common.AnswerPause
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.Pace
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskStepSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.Workflow
import sh.kettu.kit.model.WorkflowStep
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.KnownHost

/** What a session or task waits for is read when its computer comes online, once per connection. */
class WaitingRequestReadsTest {

    private var reading by mutableStateOf(true)
    private var overviewShown by mutableStateOf(false)
    private var sheetShown by mutableStateOf(false)

    private val storeScope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
    private val computers = mutableListOf<Computer>()

    @AfterEach
    fun tearDown() {
        storeScope.cancel()
        computers.forEach { it.host.stop() }
    }

    private val task = TaskSummary(
        id = "task-1",
        projectPath = "/work/app",
        title = "Ship",
        workflowId = "wf-1",
        workflowName = "Ship",
        status = TaskStatus.RUNNING,
        steps = listOf(TaskStepSummary(id = "s1", name = "Review", state = StepState.NEEDS_YOU)),
        needsYou = true,
        running = true,
        createdAt = 1_000.0,
        updatedAt = 2_000.0,
    )
    private val session = SessionSummary(
        id = "session-1",
        agentId = "codex",
        projectPath = "/work/app",
        title = "Session",
        status = SessionStatus.RUNNING,
        permissionCount = 1,
        createdAt = 1_000.0,
        updatedAt = 2_000.0,
    )

    /** A computer whose waiting items are known from the cache, before any connection. */
    private inner class Computer(keyByte: Byte) {
        var askReply: suspend () -> JsonElement = { buildJsonObject { put("entries", buildJsonArray {}) } }
        val channel = FixtureChannel()
            .handle("sessions.requests") { askReply() }
            .handle("tasks.get") {
                KettuJson.encodeToJsonElement(
                    TaskView(
                        summary = task,
                        text = "Ship it",
                        pace = Pace.BALANCED,
                        workflow = Workflow(name = "Ship", steps = listOf(WorkflowStep(id = "s1", name = "Review"))),
                        workflowHash = "hash",
                    ),
                )
            }
        val host = HostModel(
            knownHost = KnownHost(name = "Computer $keyByte", publicKey = ByteArray(32) { keyByte }),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        val asks get() = channel.recorded.count { it.method == "sessions.requests" }
        val taskReads get() = channel.recorded.count { it.method == "tasks.get" }

        init {
            computers += this
            become(ConnectionState.Connecting)
        }

        fun become(state: ConnectionState) = host.handleChannelMessage(ChannelMessage.State(state))

        /** The session as the computer last said it is. */
        var said = session

        /** The requests that wait on the computer now. */
        fun asks(vararg ids: String) {
            askReply = { requests(*ids) }
        }

        /** A `session.summary` event, which leaves `updatedAt` as it was. */
        fun says(store: RequestStore, count: Int) {
            said = session.copy(permissionCount = count)
            store.onSessionSummary(host, said)
        }

        fun ui(): HostUiState = host.state.value.copy(sessions = listOf(said), tasks = listOf(task))
    }

    private fun requests(vararg ids: String): JsonElement = buildJsonObject {
        put(
            "entries",
            buildJsonArray {
                for (id in ids) {
                    add(
                        KettuJson.parseToJsonElement(
                            """
                            {
                              "kind": "tool",
                              "id": "tool-$id",
                              "title": "Run",
                              "permission": {
                                "requestId": "$id",
                                "options": [{ "id": "allow", "name": "Allow", "kind": "allow_once" }]
                              }
                            }
                            """.trimIndent(),
                        ),
                    )
                }
            },
        )
    }

    /** What Overview and "Needs you" list for the session. */
    private fun RequestStore.shows(computer: Computer): List<WaitingRequestEntry> {
        val states = mapOf(computer.host.id to computer.ui())
        val answers = mapOf(computer.host.id to computer.host.answers.state.value)
        return collectEntries(listOf(computer.host), states, answers).filter { it.sessionId == session.id }
    }

    private fun RequestStore.ids(computer: Computer) = shows(computer).map { it.request?.answerKey }

    private fun check(
        vararg shown: Computer,
        block: suspend (store: RequestStore, recompose: () -> Unit) -> Unit,
    ) = runTest {
        val store = RequestStore(storeScope)
        fun states() = shown.associate { it.host.id to it.ui() }
        var hostStates by mutableStateOf(states())
        withComposition(
            content = {
                WaitingRequestReads(
                    store,
                    shown.map { it.host },
                    hostStates,
                    reading = reading,
                    overviewShown = overviewShown,
                    sheetShown = sheetShown,
                )
            },
        ) { pumpFrame ->
            block(store) {
                hostStates = states()
                pumpFrame()
                pumpFrame()
            }
        }
    }

    @Test
    fun `cached waiting items are read once their computer connects`() {
        val computer = Computer(1)
        check(computer) { store, recompose ->
            assertEquals(0, computer.asks)
            assertEquals(0, computer.taskReads)

            computer.become(ConnectionState.Online)
            recompose()

            assertNotNull(store.state.value.asksByKey["${computer.host.id}/session-1"])
            assertNotNull(store.state.value.taskViewFor(computer.host.id, "task-1"))
            recompose()
            assertEquals(1, computer.asks)
            assertEquals(1, computer.taskReads)
        }
    }

    @Test
    fun `computers that connect one after another are each read once`() {
        val first = Computer(1)
        val second = Computer(2)
        check(first, second) { _, recompose ->
            first.become(ConnectionState.Online)
            recompose()
            assertEquals(listOf(1, 1, 0, 0), listOf(first.asks, first.taskReads, second.asks, second.taskReads))

            second.become(ConnectionState.Online)
            recompose()
            assertEquals(listOf(1, 1, 1, 1), listOf(first.asks, first.taskReads, second.asks, second.taskReads))
        }
    }

    @Test
    fun `a new connection reads again and keeps what is shown until then`() {
        val computer = Computer(1)
        check(computer) { store, recompose ->
            computer.become(ConnectionState.Online)
            recompose()

            computer.become(ConnectionState.Reconnecting)
            recompose()
            assertNotNull(store.state.value.asksByKey["${computer.host.id}/session-1"])
            assertNotNull(store.state.value.taskViewFor(computer.host.id, "task-1"))
            assertEquals(1, computer.asks)

            computer.become(ConnectionState.Online)
            recompose()
            assertEquals(2, computer.asks)
            assertEquals(2, computer.taskReads)
        }
    }

    @Test
    fun `a read that dies with its connection does not swallow the next one`() {
        val computer = Computer(1)
        val firstReply = CompletableDeferred<JsonElement>()
        val reply = computer.askReply
        computer.askReply = { firstReply.await() }
        check(computer) { store, recompose ->
            computer.become(ConnectionState.Online)
            recompose()
            computer.askReply = reply
            computer.become(ConnectionState.Reconnecting)
            recompose()
            computer.become(ConnectionState.Online)
            recompose()

            firstReply.completeExceptionally(HostRpcException("closed", "closed"))
            recompose()

            assertEquals(2, computer.asks)
            assertNotNull(store.state.value.asksByKey["${computer.host.id}/session-1"])
        }
    }

    @Test
    fun `a request replaced by another is read again although nothing else changed`() {
        val computer = Computer(1)
        computer.asks("first")
        check(computer) { store, recompose ->
            computer.become(ConnectionState.Online)
            recompose()
            assertEquals(listOf("first"), store.ids(computer))
            computer.says(store, 1)
            assertEquals(1, computer.asks)

            // Another page is open; the list of sessions never shows the moment with none waiting.
            reading = false
            recompose()
            computer.asks("second")
            computer.says(store, 0)
            computer.says(store, 1)
            assertEquals(listOf("second"), store.ids(computer))

            reading = true
            recompose()
            assertEquals(listOf("second"), store.ids(computer))
        }
    }

    @Test
    fun `one of two answered elsewhere leaves the list although nothing else changed`() {
        val computer = Computer(1)
        computer.asks("tests", "status")
        check(computer) { store, recompose ->
            computer.said = session.copy(permissionCount = 2)
            computer.become(ConnectionState.Online)
            recompose()
            assertEquals(setOf("tests", "status"), store.ids(computer).toSet())

            // By the list of sessions alone, as after an event was missed.
            computer.asks("status")
            computer.said = session.copy(permissionCount = 1)
            recompose()
            assertEquals(listOf("status"), store.ids(computer))
            assertEquals(2, computer.asks)

            // By the event alone, as while the app shows nothing.
            reading = false
            recompose()
            computer.says(store, 2)
            computer.asks("other")
            computer.says(store, 1)
            assertEquals(listOf("other"), store.ids(computer))
        }
    }

    @Test
    fun `Overview and Needs you read again each time they come up, the app's return does too`() {
        val computer = Computer(1)
        computer.asks("first")
        check(computer) { store, recompose ->
            computer.become(ConnectionState.Online)
            recompose()

            computer.asks("second")
            overviewShown = true
            recompose()
            assertEquals(listOf("second"), store.ids(computer))
            assertEquals(2, computer.asks)

            computer.asks("third")
            sheetShown = true
            recompose()
            assertEquals(listOf("third"), store.ids(computer))
            assertEquals(3, computer.asks)

            computer.asks("fourth")
            store.rereadSessionAsks(
                store.collectAskTargets(listOf(computer.host), mapOf(computer.host.id to computer.ui())),
            )
            assertEquals(listOf("fourth"), store.ids(computer))
        }
    }

    @Test
    fun `a read from before the change is not shown, and is done again`() {
        val computer = Computer(1)
        val early = CompletableDeferred<JsonElement>()
        computer.askReply = { early.await() }
        check(computer) { store, recompose ->
            computer.become(ConnectionState.Online)
            recompose()
            store.rereadSession(computer.host, session.id)

            // The second read is held, so that what the first one brought would stay on show.
            val late = CompletableDeferred<JsonElement>()
            computer.askReply = { late.await() }
            early.complete(requests("first"))
            recompose()
            assertEquals(2, computer.asks)
            assertNull(store.state.value.asksByKey["${computer.host.id}/${session.id}"])

            late.complete(requests("second"))
            recompose()
            assertEquals(listOf("second"), store.ids(computer))
        }
    }

    @Test
    fun `what a read puts in place of the shown request holds answers, the same request does not`() {
        val computer = Computer(1)
        computer.asks("first")
        var time = 1_000L
        val pause = AnswerPause { time }
        check(computer) { store, recompose ->
            fun show() {
                val entries = store.shows(computer)
                pause.show(entries.firstOrNull()?.answerable(), entries.map { it.id })
            }
            computer.become(ConnectionState.Online)
            recompose()
            show()
            assertTrue(pause.active)
            time += ANSWER_PAUSE_OPEN_MS
            val openCount = pause.count
            val before = store.shows(computer).map { it.id }

            overviewShown = true
            recompose()
            show()
            assertEquals(2, computer.asks)
            assertEquals(before, store.shows(computer).map { it.id })
            assertEquals(openCount, pause.count)

            computer.asks("second")
            sheetShown = true
            recompose()
            show()
            assertTrue(pause.active)
            time += ANSWER_PAUSE_MS

            // The page may also see the moment with none waiting.
            computer.asks("third")
            computer.says(store, 0)
            show()
            assertFalse(pause.active)
            computer.says(store, 1)
            show()
            assertEquals(listOf("third"), store.ids(computer))
            assertTrue(pause.active)
        }
    }

    @Test
    fun `a request shown on a widget or notification is gone once others were read without it`() {
        val computer = Computer(1)
        computer.asks("status")
        check(computer) { store, recompose ->
            computer.become(ConnectionState.Online)
            recompose()
            val waiting = store.state.value.waitingRequestsFor(computer.host.id, session.id)
            assertTrue(isRequestGone("tests", waiting))
            assertFalse(isRequestGone("status", waiting))
            assertFalse(isRequestGone(null, waiting))
            assertFalse(isRequestGone("tests", emptyList()))
        }
    }
}
