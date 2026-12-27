package cn.sparkon.tutti.app

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.encodeToJsonElement
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.BotChat
import sh.kettu.kit.model.BotChatKind
import sh.kettu.kit.model.BotList
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.SessionProviderArg
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.remote.KnownHost
import java.io.File

/** What a Bot chat holds before its first message, over leaving it and starting the app again. */
class BotChatDraftTest {
    private val bot = BotView(
        id = "bot-ops",
        name = "Ops",
        handle = "ops",
        agentId = "claude-code",
        chats = listOf(BotChat(id = "main", kind = BotChatKind.MAIN, sessionId = null)),
    )

    private var sendGate = CompletableDeferred(Unit)
    private var held = listOf("att-1", "att-2")

    private fun channel(): FixtureChannel {
        var uploads = 0
        return FixtureChannel()
            .handle("bots.list") { KettuJson.encodeToJsonElement(BotList(bots = listOf(bot))) }
            .handle("attachments.add") {
                uploads += 1
                KettuJson.encodeToJsonElement(
                    Attachment(id = "att-$uploads", type = "file", name = "file-$uploads.txt", mimeType = "text/plain", size = 4),
                )
            }
            .handle("attachments.held") { JsonArray(held.map { JsonPrimitive(it) }) }
            .respondOk("attachments.remove")
            .handle("bots.sendChat") {
                sendGate.await()
                throw HostRpcException("internal", "Temporary error")
            }
            .handle("agents.options") { buildJsonArray {} }
    }

    /** One run of the app: a host with its drafts on disk. */
    private fun run(folder: File, channel: FixtureChannel = channel(), body: suspend (HostModel) -> Unit) = runBlocking {
        val drafts = DraftStore(folder = folder, delayMillis = 0L)
        val host = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 7 }),
            channel = channel,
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

    private fun BotComposerController.attach() =
        attachBatch(listOf({ Triple("a".toByteArray(), "text/plain", "a.txt") }))

    @Test
    fun `text, attachments and picks are there on the next visit and after a restart`(@TempDir folder: File) {
        val provider = SessionProviderView(providerId = "prov-1", model = "m-1")
        val channel = channel()
        run(folder, channel) { host ->
            val composer = host.botComposer(bot.id, "main")
            composer.selectPreSessionAgent("codex", bot, emptyList())
            composer.pickPreSessionOption("reasoning_effort", ConfigValue.Text("low"), "codex", emptyList())
            composer.updateDraft("Half a thought")
            composer.attach()
            assertEquals("Half a thought", host.botComposer(bot.id, "main").state.value.draft)
            assertEquals("", host.botComposer(bot.id, "other").state.value.draft)
        }
        // Leaving keeps the attachment on the computer, which the draft still names.
        assertTrue(channel.recorded.none { it.method == "attachments.remove" })

        run(folder) { host ->
            val composer = host.botComposer(bot.id, "main")
            composer.checkRestoredAttachments()
            val state = composer.state.value
            assertEquals("Half a thought", state.draft)
            assertEquals(listOf("att-1"), state.attachments.map { it.id })
            assertEquals("codex", state.agentId)
            assertEquals(mapOf("reasoning_effort" to ConfigValue.Text("low")), state.preSessionPicks)
            assertEquals("", host.botComposer(bot.id, "other").state.value.draft)
        }

        // A provider's model and the official account are told apart.
        for (picked in listOf(SessionProviderArg.Provider(provider), SessionProviderArg.Official)) {
            val state = BotPreSessionState(provider = picked)
            assertEquals(picked, BotPreSessionState.of(state.toDraft()).provider)
        }
        assertTrue(BotPreSessionState().toDraft().isEmpty)
    }

    @Test
    fun `an attachment the computer no longer has is dropped`(@TempDir folder: File) {
        run(folder) { host ->
            host.botComposer(bot.id, "main").apply {
                attach()
                attach()
            }
        }
        held = listOf("att-2")
        run(folder) { host ->
            val composer = host.botComposer(bot.id, "main")
            composer.checkRestoredAttachments()
            assertEquals(listOf("att-2"), composer.state.value.attachments.map { it.id })
        }
    }

    @Test
    fun `a first message that was not taken can be sent again after a restart, as it was`(@TempDir folder: File) {
        run(folder) { host ->
            val composer = host.botComposer(bot.id, "main")
            composer.selectPreSessionAgent("codex", bot, emptyList())
            composer.updateDraft("First message")
            sendGate = CompletableDeferred()
            composer.sendFirstChatMessage(bot = bot, chatId = "main", agentOptions = emptyList())
            composer.updateDraft("Next thought")
            sendGate.complete(Unit)
            assertEquals(1, composer.state.value.unsent.size)
            composer.selectPreSessionAgent("claude-code", bot, emptyList())
        }

        val channel = channel()
        run(folder, channel) { host ->
            val composer = host.botComposer(bot.id, "main")
            assertEquals("Next thought", composer.state.value.draft)
            assertNull(composer.state.value.agentId)
            composer.retryNextUnsent()
            val sent = channel.recorded.single { it.method == "bots.sendChat" }.params
            assertEquals("main", sent.str("chatId"))
            assertEquals("codex", sent.obj("start")?.str("agentId"))
        }
    }

    @Test
    fun `a first message on its way is still there if the app ends before the answer`(@TempDir folder: File) {
        run(folder) { host ->
            val composer = host.botComposer(bot.id, "main")
            composer.updateDraft("First message")
            sendGate = CompletableDeferred()
            composer.sendFirstChatMessage(bot = bot, chatId = "main", agentOptions = emptyList())
            assertEquals("", composer.state.value.draft)
        }
        run(folder) { host ->
            assertEquals("First message", host.botComposer(bot.id, "main").state.value.draft)
        }
    }

    @Test
    fun `a draft that was emptied, or whose chat was deleted, does not come back`(@TempDir folder: File) {
        run(folder) { host ->
            host.botComposer(bot.id, "main").apply {
                updateDraft("Never mind")
                updateDraft("")
            }
            host.botComposer(bot.id, "gone").apply {
                updateDraft("Of a deleted chat")
                dispose()
            }
        }
        run(folder) { host ->
            assertFalse(host.botComposer(bot.id, "main").state.value.hasPayload)
            assertFalse(host.botComposer(bot.id, "gone").state.value.hasPayload)
        }
    }
}
