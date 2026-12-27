package cn.sparkon.tutti.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.common.ShellCommandAction
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.remote.KnownHost

/** What the buttons of a reply's command bar ask the computer for. */
class SessionShellCommandTest {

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

    private val summary = SessionSummary(
        id = "s-1",
        agentId = "claude-code",
        projectPath = "/work/demo",
        title = "Demo",
        status = SessionStatus.READY,
        createdAt = 1_000.0,
        updatedAt = 1_000.0,
    )

    private fun channel(): FixtureChannel = FixtureChannel()
        .handle("sessions.list") { KettuJson.encodeToJsonElement(listOf(summary)) }
        .handle("projects.list") { buildJsonArray {} }
        .handle("projects.noProject") { JsonNull }
        .handle("agents.list") { buildJsonArray {} }
        .handle("agents.options") { buildJsonArray {} }
        .handle("tasks.list") { buildJsonArray {} }
        .handle("bots.list") { buildJsonArray {} }
        .handle("providers.list") { buildJsonArray {} }
        .handle("agentProviders.listAll") { buildJsonObject {} }
        .respondJson(
            "terminals.create",
            """{ "id": "term-1", "projectPath": "/work/demo", "shell": "zsh", "createdAt": 100 }""",
        )
        .respondJson("sessions.runCommand", """{ "terminalId": "term-1", "notified": false }""")

    private fun tap(command: String, action: ShellCommandAction): Pair<FixtureChannel, String?> = runBlocking {
        val channel = channel()
        val host = HostModel(
            knownHost = KnownHost(name = "WorkPC", publicKey = ByteArray(32) { 7 }),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            host.refreshAll()
            host.sessionModel("s-1").shellCommand(command, action)
            channel to host.state.value.actionError
        } finally {
            host.stop()
        }
    }

    private fun FixtureChannel.sent(method: String): JsonObject? =
        recorded.lastOrNull { it.method == method }?.params

    @Test
    fun `Put in terminal types the command without starting it`() {
        // Several lines go as they are: the computer pastes them as one block, or leaves them out.
        for (command in listOf("pnpm test", "cd app\npnpm test")) {
            val (channel, error) = tap(command, ShellCommandAction.PUT_IN_TERMINAL)

            assertNull(error)
            assertNull(channel.sent("sessions.runCommand"))
            assertNull(channel.sent("terminals.input"))
            val create = requireNotNull(channel.sent("terminals.create"))
            assertEquals("/work/demo", create.str("projectPath"))
            assertEquals("s-1", create.str("sessionId"))
            // The computer refuses the request when `run` is missing.
            assertEquals(
                JsonObject(mapOf("text" to JsonPrimitive(command), "run" to JsonPrimitive(false))),
                create["command"],
            )
        }
    }

    @Test
    fun `Put in terminal refuses a command with characters that do not show`() {
        val (channel, error) = tap("echo ok\u202E # note", ShellCommandAction.PUT_IN_TERMINAL)

        assertEquals("Not put in a terminal: the command has hidden characters", error)
        assertTrue(channel.recorded.none { it.method == "terminals.create" || it.method == "sessions.runCommand" })
    }

    @Test
    fun `Run starts the command`() {
        val (channel, error) = tap("pnpm test", ShellCommandAction.RUN)

        assertNull(error)
        assertNull(channel.sent("terminals.create"))
        assertEquals("pnpm test", channel.sent("sessions.runCommand")?.str("command"))
    }
}
