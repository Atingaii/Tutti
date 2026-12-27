package cn.sparkon.tutti.app

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.overview.buildOverviewLiveJobs
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskStepSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.KnownHost

/** The phone's clock stands at [PHONE_NOW]; each computer's is wherever the test puts it. */
@OptIn(ExperimentalCoroutinesApi::class)
class HostClockHostModelTest {
    private class Computer(var hostNow: Double?, val status: SessionStatus = SessionStatus.RUNNING) : HostChannel {
        override val events: Flow<HostEvent> = MutableSharedFlow()
        val snapshotsAsked = mutableListOf<JsonObject>()

        override fun hasFeature(feature: String): Boolean = false

        override suspend fun request(method: String, params: JsonObject): JsonElement? = when (method) {
            "sessions.list" -> KettuJson.encodeToJsonElement(
                listOf(
                    SessionSummary(
                        id = "s",
                        agentId = "claude-code",
                        projectPath = "/work/app",
                        title = "Session",
                        status = status,
                        origin = SessionOrigin.USER,
                        createdAt = 1_000.0,
                        updatedAt = 2_000.0,
                        turnStartedAt = TURN_STARTED,
                    ),
                ),
            )
            "sessions.snapshot" -> {
                snapshotsAsked += params
                buildJsonObject {
                    put(
                        "session",
                        KettuJson.encodeToJsonElement(
                            SessionView(
                                id = "s",
                                agentId = "claude-code",
                                projectPath = "/work/app",
                                status = status,
                                title = "Session",
                                createdAt = 1_000.0,
                                updatedAt = 2_000.0,
                            ),
                        ),
                    )
                    put("entries", buildJsonArray {})
                    put("seq", 1)
                    hostNow?.let { put("hostNow", it) }
                }
            }
            else -> JsonNull
        }
    }

    private fun TestScope.connect(computer: Computer, key: Byte = 1) = HostModel(
        knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { key }),
        channel = computer,
        deviceCache = null,
        dispatcher = StandardTestDispatcher(testScheduler),
        nowMs = { PHONE_NOW },
    ).also { runCurrent() }

    @Test
    fun `the lists count a running turn by the computer's clock before any session is opened`() = runTest {
        val computer = Computer(hostNow = PHONE_NOW + 45_000.0)
        val host = connect(computer)
        try {
            assertEquals(-45_000L, host.state.value.clockOffsetMs)
            val job = buildOverviewLiveJobs(listOf(host to host.state.value), emptyMap()).single()
            assertEquals(TURN_STARTED.toLong() - 45_000L, job.startedAtMs)
            // Once a connection, and without the session's entries.
            host.scheduleRefresh()
            runCurrent()
            assertEquals(1, computer.snapshotsAsked.size)
            assertEquals(Int.MAX_VALUE.toString(), computer.snapshotsAsked.single()["from"].toString())
        } finally {
            host.stop()
        }
    }

    @Test
    fun `each computer has its own difference`() = runTest {
        val ahead = connect(Computer(hostNow = PHONE_NOW + 45_000.0), key = 1)
        val behind = connect(Computer(hostNow = PHONE_NOW - 90_000.0), key = 2)
        val silent = connect(Computer(hostNow = null), key = 3)
        try {
            assertEquals(
                listOf(-45_000L, 90_000L, 0L),
                listOf(ahead, behind, silent).map { it.state.value.clockOffsetMs },
            )
        } finally {
            listOf(ahead, behind, silent).forEach { it.stop() }
        }
    }

    @Test
    fun `the difference is read again after a reconnect`() = runTest {
        val computer = Computer(hostNow = PHONE_NOW + 45_000.0)
        val host = connect(computer)
        try {
            computer.hostNow = PHONE_NOW.toDouble()
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Offline()))
            runCurrent()
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
            runCurrent()
            assertEquals(0L, host.state.value.clockOffsetMs)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `nothing is asked while no turn runs`() = runTest {
        val computer = Computer(hostNow = PHONE_NOW + 45_000.0, status = SessionStatus.READY)
        val host = connect(computer)
        try {
            assertEquals(emptyList<JsonObject>(), computer.snapshotsAsked)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `clock difference is read when only a workflow step session is running`() = runTest {
        val workflowComputer = object : HostChannel {
            override val events: Flow<HostEvent> = MutableSharedFlow()
            val snapshotsAsked = mutableListOf<JsonObject>()
            override fun hasFeature(feature: String): Boolean = false
            override suspend fun request(method: String, params: JsonObject): JsonElement? = when (method) {
                "sessions.list" -> buildJsonArray {}
                "tasks.list" -> KettuJson.encodeToJsonElement(
                    listOf(
                        TaskSummary(
                            id = "task-1",
                            projectPath = "/work/app",
                            title = "Workflow",
                            workflowId = "wf-1",
                            workflowName = "Feature",
                            status = TaskStatus.RUNNING,
                            steps = listOf(
                                TaskStepSummary(
                                    id = "impl",
                                    name = "Implement",
                                    state = StepState.RUNNING,
                                    rounds = 1,
                                    agentId = "codex",
                                    sessionId = "sess-step-1",
                                    startedAt = TURN_STARTED,
                                ),
                            ),
                            createdAt = 1_000.0,
                            updatedAt = 2_000.0,
                        ),
                    ),
                )
                "sessions.snapshot" -> {
                    snapshotsAsked += params
                    buildJsonObject {
                        put(
                            "session",
                            KettuJson.encodeToJsonElement(
                                SessionView(
                                    id = "sess-step-1",
                                    agentId = "codex",
                                    projectPath = "/work/app",
                                    status = SessionStatus.RUNNING,
                                    title = "Implement",
                                    createdAt = 1_000.0,
                                    updatedAt = 2_000.0,
                                ),
                            ),
                        )
                        put("entries", buildJsonArray {})
                        put("seq", 1)
                        put("hostNow", PHONE_NOW - 300_000.0)
                    }
                }
                else -> JsonNull
            }
        }
        val host = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 9 }),
            channel = workflowComputer,
            deviceCache = null,
            dispatcher = StandardTestDispatcher(testScheduler),
            nowMs = { PHONE_NOW },
        ).also { runCurrent() }
        try {
            assertEquals(300_000L, host.state.value.clockOffsetMs)
            assertEquals(1, workflowComputer.snapshotsAsked.size)
            assertEquals("\"sess-step-1\"", workflowComputer.snapshotsAsked.single()["sessionId"].toString())
        } finally {
            host.stop()
        }
    }

    private companion object {
        const val PHONE_NOW = 1_800_000_000_000L
        const val TURN_STARTED = 1_799_999_900_000.0
    }
}
