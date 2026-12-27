package sh.kettu.kit.client

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.CoroutineScope
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ArtifactComment
import sh.kettu.kit.model.ArtifactComments
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.CommentAnchor
import sh.kettu.kit.model.CommentThread
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.DraftStore
import sh.kettu.kit.model.ModelJson
import sh.kettu.kit.model.SessionDraft
import sh.kettu.kit.model.UnsentMessage
import sh.kettu.kit.model.UserContent
import java.io.File

/** A host that runs each `requestId` once, and whose answers can be lost on the way back. */
private class LossyHost {
    val ran = mutableListOf<String>()
    val ids = mutableListOf<String?>()
    val known = mutableSetOf<String>()
    var lost = 0
    var checks = 0
    var knowsChecks = true
    var refusesNext = false

    val client = HostClient(FixtureChannel(fallback = ::answer))

    private fun answer(method: String, params: JsonObject): JsonElement? {
        if (method == "sessions.checkSend") {
            checks += 1
            if (!knowsChecks) throw HostRpcException("unknown_method", "")
            return buildJsonObject { put("sent", params.str("requestId") in known) }
        }
        val id = params.str("requestId")
        ids += id
        if (refusesNext) {
            refusesNext = false
            throw HostRpcException("invalid_params", "No")
        }
        if (id == null || known.add(id)) ran += method
        if (lost > 0) {
            lost -= 1
            throw HostRpcException("host_restarted", "")
        }
        return JsonNull
    }
}

class PendingSendTest {
    private val dropped = HostRpcException("host_restarted", "")
    private val refused = HostRpcException("invalid_params", "No")
    private val offline = HostRpcException("offline", "")

    private fun text(text: String) = listOf<UserContent>(UserContent.Text(text))

    private fun file(id: String): UserContent = UserContent.Ref(
        ContentRef.AttachmentRef(Attachment(id = id, type = "file", name = "a.txt", mimeType = "text/plain", size = 1)),
    )

    private fun next(before: PendingSend?, text: String, options: String = "a") =
        PendingSend.next(before, "s1", PendingSend.message(text(text)), options)

    @Test
    fun `every send carries its id`() = runBlocking {
        val channel = FixtureChannel(fallback = { _, _ -> JsonNull })
        val client = HostClient(channel)
        val go = text("Go")
        client.prompt("s1", go, requestId = "r1")
        client.queue("s1", go, requestId = "r1")
        client.switchAgent("s1", "codex", go, requestId = "r1")
        client.sideAsk("s1", "Why?", requestId = "r1")
        // Their answers are not made up here.
        runCatching { client.delegate("s1", "codex", go, requestId = "r1") }
        runCatching { client.sendBotChat("b1", "main", "Go", requestId = "r1") }
        runCatching { client.handoffToBot("b1", "s1", "Go", requestId = "r1") }
        assertEquals(7, channel.recorded.size)
        assertTrue(channel.recorded.all { it.params.str("requestId") == "r1" })
        client.prompt("s1", go)
        assertFalse("requestId" in channel.lastRequest!!.params)
    }

    @Test
    fun `only an unchanged retry keeps the id`() {
        val first = next(null, "Run the tests")
        val kept = first.failed(dropped)!!
        assertTrue(kept.unsure)
        assertEquals(first.requestId, next(kept, "Run the tests").requestId)
        assertEquals(first.requestId, next(kept, " Run the tests\n").requestId)
        assertNotEquals(first.requestId, next(kept, "Run all the tests").requestId)
        assertNotEquals(first.requestId, next(kept, "Run the tests", options = "b").requestId)
        assertNotEquals(first.requestId, next(kept.withOtherOptions(), "Run the tests").requestId)
        // Confirmed, or refused by the host: a new send.
        assertNotEquals(first.requestId, next(null, "Run the tests").requestId)
        assertNull(first.failed(refused))
    }

    @Test
    fun `the message is its text and what goes with it`() {
        val plain = PendingSend.message(text("Fix"))
        assertEquals(plain, PendingSend.message(text("Fix ")))
        assertNotEquals(plain, PendingSend.message(text("Fix") + file("a1")))
        assertNotEquals(PendingSend.message(text("Fix") + file("a1")), PendingSend.message(text("Fix") + file("a2")))
        assertNotEquals(PendingSend.message(listOf(file("x"))), PendingSend.message(text("x")))
    }

    @Test
    fun `a send that may have arrived stays so whatever the next try says`() {
        val kept = next(null, "Go").failed(HostRpcException("timeout", ""))!!
        assertEquals(kept, kept.failed(refused))
        assertEquals(kept, kept.failed(offline))
        // Never left the phone.
        assertNull(next(null, "Go").failed(offline))
    }

    @Test
    fun `outlives the app with the draft and the unsent messages`(@TempDir folder: File) {
        val kept = next(null, "Go").failed(dropped)!!
        val held = next(null, "Later")
        val store = DraftStore(folder, delayMillis = 60_000L)
        val unsent = UnsentMessage(id = "m1", text = "Later", content = text("Later"), createdAt = 1L, send = held)
        store.save("h1", "s1", SessionDraft(text = "Go", unsent = listOf(unsent), pending = kept))
        store.flushNow()
        val read = DraftStore(folder, delayMillis = 60_000L).read("h1", "s1")!!
        assertEquals(kept, read.pending)
        assertEquals(held, read.unsent.single().send)
        // Nothing left to send: the send goes with the draft.
        assertTrue(SessionDraft(pending = kept).isEmpty)
    }

    @Test
    fun `reads drafts from before sends had ids`() {
        val draft = ModelJson.decodeFromString(
            SessionDraft.serializer(),
            """{"text":"Go","unsent":[{"id":"m1","text":"Later","content":[],"createdAt":1}]}""",
        )
        assertNull(draft.pending)
        assertNull(draft.unsent.single().send)
    }

    @Test
    fun `asks until the host says it arrived`() = runBlocking {
        val host = LossyHost()
        val pending = next(null, "Go")
        val waited = mutableListOf<Long>()
        val arrived = pending.confirm(host.client, isCurrent = { true }, wait = {
            waited += it
            if (waited.size == 3) host.known += pending.requestId
        })
        assertTrue(arrived)
        assertEquals(PendingSend.WAITS_MS.subList(1, 4), waited)
    }

    @Test
    fun `stops asking an old host and for a send nobody waits for`() = runBlocking {
        val host = LossyHost()
        assertFalse(next(null, "Go").confirm(host.client, isCurrent = { false }, wait = {}))
        assertEquals(0, host.checks)
        host.knowsChecks = false
        assertFalse(next(null, "Go").confirm(host.client, isCurrent = { true }, wait = {}))
        assertEquals(1, host.checks)
    }

    private suspend fun SendOnce.queue(host: LossyHost, text: String, arrived: suspend () -> Unit = {}, untilAnswered: Boolean = false) =
        runCatching {
            send("continue:e1", "s1", listOf(text), untilAnswered = untilAnswered, arrived = arrived) {
                host.client.queue("s1", text(text), requestId = it)
            }
        }

    @Test
    fun `without a draft, the same message sent again runs once`() = runBlocking {
        val host = LossyHost()
        host.knowsChecks = false
        host.lost = 1
        val once = SendOnce(host.client, CoroutineScope(Dispatchers.Unconfined), wait = {})
        assertTrue(once.queue(host, "Continue").isFailure)
        assertTrue(once.isUnsure("continue:e1", "s1", listOf("Continue")))
        assertTrue(once.queue(host, "Continue").isSuccess)
        assertEquals(1, host.ran.size)
        assertEquals(1, host.ids.toSet().size)
        // Answered, so the next one is another message, as is one with other words.
        once.queue(host, "Continue")
        once.queue(host, "Go")
        assertEquals(3, host.ran.size)
    }

    @Test
    fun `without a draft, a refused message is a new one and one that arrived is told`() = runBlocking {
        val host = LossyHost()
        val once = SendOnce(host.client, CoroutineScope(Dispatchers.Unconfined), wait = {})
        host.refusesNext = true
        once.queue(host, "Continue")
        once.queue(host, "Continue")
        assertEquals(2, host.ids.toSet().size)

        host.lost = 1
        var told = 0
        once.queue(host, "Continue", arrived = { told += 1 })
        assertEquals(1, told)
        assertFalse(once.isUnsure("continue:e1", "s1", listOf("Continue")))

        // One whose answer the caller needs keeps its id until it comes.
        host.lost = 1
        once.queue(host, "Continue", untilAnswered = true)
        val ran = host.ran.size
        once.queue(host, "Continue", untilAnswered = true)
        assertEquals(ran, host.ran.size)
    }

    @Test
    fun `comments sent again are the same, though each prompt has a mark of its own`() {
        fun threads(body: String) = listOf(
            CommentThread(
                id = "t1",
                anchor = CommentAnchor(version = 2, text = "Sign up"),
                comments = listOf(ArtifactComment(ArtifactComment.Author("Sam"), 1.0, body)),
            ),
        )
        fun prompt() = ArtifactComments.prompt("a1", "Page", 2, threads("Make it blue"))
        fun sent(body: String) = ArtifactComments.sent("a1", "Page", 2, threads(body))
        assertNotEquals(prompt(), prompt())
        assertEquals(sent("Make it blue"), sent("Make it blue"))
        assertNotEquals(sent("Make it blue"), sent("Make it green"))
    }
}
