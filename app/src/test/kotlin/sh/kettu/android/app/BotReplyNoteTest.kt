package cn.sparkon.tutti.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import cn.sparkon.tutti.ui.session.addReplyNote
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str
import sh.kettu.kit.model.BotSessionRef
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.remote.KnownHost
import java.io.File

/** A note on a Bot's reply goes to that chat's composer, stays in its draft, and leaves once sent. */
class BotReplyNoteTest {
    private fun botChat(sessionId: String): JsonObject = buildJsonObject {
        val view = SessionView(
            id = sessionId,
            agentId = "claude-code",
            projectPath = "/work/demo",
            status = SessionStatus.READY,
            title = "Default chat",
            origin = SessionOrigin.BOT_MAIN,
            bot = BotSessionRef(botId = "bot-1", role = BotSessionRef.Role.MAIN),
        )
        put("session", KettuJson.encodeToJsonElement(view))
        put("entries", buildJsonArray {})
        put("seq", 1)
    }

    private fun channel() = FixtureChannel()
        .handle("sessions.open") { botChat(it.str("sessionId").orEmpty()) }
        .handle("sessions.snapshot") { botChat(it.str("sessionId").orEmpty()) }
        .handle("sessions.watch") { JsonNull }
        .respondOk("sessions.unwatch")
        .respondOk("sessions.attachEarly")
        .respondOk("sessions.prompt")
        .handle("sessions.context") { JsonNull }
        .handle("workflows.suggestions") { buildJsonArray {} }
        .handle("browser.tabs") { buildJsonArray {} }

    private fun host(channel: FixtureChannel, drafts: DraftStore) = HostModel(
        knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 9 }),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
        drafts = drafts,
    )

    @Test
    fun `a note on a Bot's reply is kept with that chat's draft and sent with the next message`(
        @TempDir folder: File,
    ) = runBlocking {
        val firstDrafts = DraftStore(folder = folder, delayMillis = 0L)
        val firstHost = host(channel(), firstDrafts)
        var added = 0
        try {
            val chat = firstHost.sessionModel("bot-chat")
            chat.open()
            addReplyNote(chat, quote = "Ship on Friday", note = "Make it Monday", onAdded = { added += 1 })
            assertEquals(1, added)
            assertTrue(chat.state.value.hasContextChips)
            assertTrue(chat.state.value.hasDraftPayload)
            assertFalse(firstHost.sessionModel("other-chat").state.value.hasContextChips)
        } finally {
            firstHost.stop()
            firstDrafts.flushNow()
        }

        val channel = channel()
        val drafts = DraftStore(folder = folder, delayMillis = 0L)
        val laterHost = host(channel, drafts)
        try {
            assertFalse(laterHost.sessionModel("other-chat").state.value.hasContextChips)
            val chat = laterHost.sessionModel("bot-chat")
            val note = chat.state.value.annotations.single()
            assertEquals("Ship on Friday", note.quote)
            assertEquals("Make it Monday", note.note)

            chat.open()
            chat.updateDraft("and tell the team")
            chat.send()
            val sent = channel.recorded.single { it.method == "sessions.prompt" }.params
            assertEquals(
                "> Ship on Friday\nMake it Monday\n\nand tell the team",
                sent["content"]!!.jsonArray.single().jsonObject.str("text"),
            )
            assertFalse(chat.state.value.hasContextChips)
            assertEquals("", chat.state.value.draft)
        } finally {
            laterHost.stop()
            drafts.flushNow()
        }
        assertTrue(DraftStore(folder = folder, delayMillis = 0L).let { host(channel(), it) }
            .sessionModel("bot-chat").state.value.annotations.isEmpty())
    }

    @Test
    fun `a quote brought to a Bot chat goes after what its composer holds, once`() {
        assertEquals("About “Menu”: ", draftWithQuote("", "About “Menu”: "))
        assertEquals("Half a thought\nAbout “Menu”: ", draftWithQuote("Half a thought ", "About “Menu”: "))
        assertEquals("About “Menu”: add salads", draftWithQuote("About “Menu”: add salads", "About “Menu”: "))
    }
}
