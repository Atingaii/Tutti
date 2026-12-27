package cn.sparkon.tutti.app

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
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
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import sh.kettu.kit.model.BotChat
import sh.kettu.kit.model.BotChatKind
import sh.kettu.kit.model.BotList
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.remote.KnownHost
import java.io.File

/** A message whose answer was lost runs once, however often it is sent again. */
class SendAgainTest {
    private lateinit var locale: String

    @BeforeEach
    fun setUp() {
        locale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = locale
    }

    private val unsure = "Studio didn't answer, so this message may have arrived. It stays here for now."
    private val bot = BotView(
        id = "b1",
        name = "Ops",
        handle = "ops",
        agentId = "claude-code",
        chats = listOf(BotChat(id = "main", kind = BotChatKind.USER, sessionId = null)),
    )

    /** Runs each `requestId` once. The answers to the next [lost] messages don't come back. */
    private inner class Computer {
        val ran = mutableListOf<String>()
        val ids = mutableListOf<String?>()
        val known = mutableSetOf<String>()
        var lost = 0
        var tells = true
        /** Holds the next message's answer. */
        var gate: CompletableDeferred<Unit>? = null

        val channel = FixtureChannel(fallback = ::answer)

        private suspend fun answer(method: String, params: JsonObject): JsonElement? {
            when (method) {
                "sessions.prompt", "sessions.queue", "sessions.switchAgent", "bots.sendChat", "bots.handoff" -> Unit
                "sessions.checkSend" -> {
                    if (!tells) throw HostRpcException("unknown_method", "")
                    return buildJsonObject { put("sent", params.str("requestId") in known) }
                }
                "bots.list" -> return KettuJson.encodeToJsonElement(BotList(bots = listOf(bot)))
                else -> throw HostRpcException("internal", "Not made up")
            }
            val id = params.str("requestId")
            ids += id
            if (id == null || known.add(id)) ran += method
            gate?.await()
            if (lost > 0) {
                lost -= 1
                throw HostRpcException("host_restarted", "Dropped")
            }
            return if (method == "bots.sendChat") {
                KettuJson.parseToJsonElement(
                    """{"sessionId":"s9","bot":{"id":"b1","name":"Ops","handle":"ops","agentId":"claude-code"}}""",
                )
            } else {
                JsonNull
            }
        }
    }

    /** One run of the app, with its drafts on disk. */
    private fun run(folder: File, computer: Computer, body: suspend (HostModel) -> Unit) = runBlocking {
        val drafts = DraftStore(folder = folder, delayMillis = 0L)
        val host = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 7 }),
            channel = computer.channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
            drafts = drafts,
        )
        try {
            host.refreshBots()
            body(host)
        } finally {
            host.stop()
            drafts.flushNow()
        }
    }

    @Test
    fun `a message without an answer stays in the box and runs once when sent again, after a restart too`(
        @TempDir folder: File,
    ) {
        val computer = Computer().apply { lost = 1; tells = false }
        run(folder, computer) { host ->
            val session = host.sessionModel("s1")
            session.updateDraft("Run the tests")
            session.send()
            assertEquals("Run the tests", session.state.value.draft)
            assertTrue(session.state.value.pendingSend!!.unsure)
            // Said over the draft, not as a failure.
            assertNull(host.state.value.actionError)
        }
        run(folder, computer) { host ->
            val session = host.sessionModel("s1")
            assertTrue(session.state.value.pendingSend!!.unsure)
            session.send()
            assertEquals("", session.state.value.draft)
            assertNull(session.state.value.pendingSend)
        }
        assertEquals(1, computer.ran.size)
        assertEquals(1, computer.ids.toSet().size)
    }

    @Test
    fun `a changed message is a new one, as is the same one with something else picked`(@TempDir folder: File) {
        val computer = Computer().apply { lost = 3; tells = false }
        run(folder, computer) { host ->
            val session = host.sessionModel("s1")
            session.updateDraft("Run the tests")
            session.send()
            session.updateDraft("Run all the tests")
            session.send()
            session.setConfigOption("model", ConfigValue.Text("b"))
            session.send()
            assertEquals(3, computer.ran.size)
            // Emptied, so what is written next has nothing to do with it.
            session.updateDraft("")
            assertNull(session.state.value.pendingSend)
        }
    }

    @Test
    fun `once the computer says it arrived the draft goes, and an edited one stays`(@TempDir folder: File) {
        val computer = Computer().apply { lost = 1 }
        run(folder, computer) { host ->
            val session = host.sessionModel("s1")
            session.updateDraft("Run the tests")
            session.send()
            assertEquals("", session.state.value.draft)
            assertNull(session.state.value.pendingSend)

            computer.lost = 1
            computer.tells = false
            session.updateDraft("Run the tests")
            session.send()
            session.updateDraft("Run the tests, then stop")
            computer.tells = true
            session.onHostResumed()
            assertEquals("Run the tests, then stop", session.state.value.draft)
            assertNull(session.state.value.pendingSend)
        }
    }

    @Test
    fun `a message on its way when the app ends is there on the next run with its send`(@TempDir folder: File) {
        val computer = Computer().apply { gate = CompletableDeferred(); tells = false }
        val left = File(folder, "left")
        run(File(folder, "app"), computer) { host ->
            val session = host.sessionModel("s1")
            session.updateDraft("Run the tests")
            session.send()
            assertEquals("", session.state.value.draft)
            DraftStore(left, delayMillis = 0L).apply {
                save(host.id, "s1", host.readDraft("s1")!!)
                flushNow()
            }
        }
        computer.gate = null
        run(left, computer) { host ->
            val session = host.sessionModel("s1")
            val held = session.state.value.unsent.single()
            assertEquals(unsure, held.failure)
            session.retryUnsent(held.id)
            assertTrue(session.state.value.unsent.isEmpty())
        }
        assertEquals(1, computer.ran.size)
    }

    @Test
    fun `an unsent message put back in an empty box keeps its send`(@TempDir folder: File) {
        val computer = Computer().apply { gate = CompletableDeferred(); lost = 1; tells = false }
        run(folder, computer) { host ->
            val session = host.sessionModel("s1")
            session.updateDraft("Run the tests")
            session.send()
            session.updateDraft("Later")
            computer.gate!!.complete(Unit)
            val held = session.state.value.unsent.single()
            assertEquals(unsure, held.failure)
            session.updateDraft("")
            session.editUnsent(held.id)
            assertEquals("Run the tests", session.state.value.draft)
            session.send()
            assertEquals(1, computer.ran.size)
        }
    }

    @Test
    fun `Continue without an answer runs once`(@TempDir folder: File) {
        val computer = Computer().apply { lost = 1; tells = false }
        run(folder, computer) { host ->
            val session = host.sessionModel("s1")
            session.resumeTurn()
            assertEquals("Studio didn't answer, so the message may have arrived.", host.state.value.actionError)
            session.resumeTurn()
            assertEquals(listOf("sessions.queue"), computer.ran)
        }
    }

    @Test
    fun `a Bot's first message runs once when sent again after a restart`(@TempDir folder: File) {
        val computer = Computer().apply { lost = 1; tells = false }
        run(folder, computer) { host ->
            val composer = host.botComposer("b1", "main")
            composer.updateDraft("Run the tests")
            composer.sendFirstChatMessage(bot, "main", emptyList())
            assertEquals("Run the tests", composer.state.value.draft)
            assertNotNull(composer.state.value.pendingSend)
        }
        run(folder, computer) { host ->
            val composer = host.botComposer("b1", "main")
            assertTrue(composer.state.value.pendingSend!!.unsure)
            var opened: String? = null
            composer.sendFirstChatMessage(bot, "main", emptyList(), onSuccess = { opened = it })
            assertEquals("s9", opened)
            assertNull(composer.state.value.pendingSend)
        }
        assertEquals(1, computer.ran.size)
    }

    @Test
    fun `a Bot's first message goes once the computer says it arrived`(@TempDir folder: File) {
        val computer = Computer().apply { lost = 1; tells = false }
        run(folder, computer) { host ->
            val composer = host.botComposer("b1", "main")
            composer.updateDraft("Run the tests")
            composer.sendFirstChatMessage(bot, "main", emptyList())
            computer.tells = true
            composer.checkPendingSends()
            assertEquals("", composer.state.value.draft)
            assertNull(composer.state.value.pendingSend)
        }
        run(folder, computer) { host -> assertEquals("", host.botComposer("b1", "main").state.value.draft) }
    }

    @Test
    fun `a Bot's first message that arrived is not sent again in the chat it started`(@TempDir folder: File) {
        val computer = Computer().apply { lost = 1; tells = false }
        run(folder, computer) { host ->
            val composer = host.botComposer("b1", "main")
            composer.updateDraft("Run the tests")
            composer.sendFirstChatMessage(bot, "main", emptyList())
            // The chat got its session, which the computer tells before it says anything of the message.
            val session = host.sessionModel("s9")
            composer.migrateDraftTo(session)
            assertEquals("Run the tests", session.state.value.draft)
            computer.tells = true
            session.send()
            assertEquals(listOf("bots.sendChat"), computer.ran)
            assertEquals("", session.state.value.draft)
        }
    }
}
