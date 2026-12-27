package cn.sparkon.tutti.app

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonNull
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.system.KettuNotificationManager
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.QuestionAnswer
import sh.kettu.kit.remote.KnownHost

/** An answer typed under a question's notification that was not used keeps its text. */
class TypedAnswerTest {

    private val typed = "Monday, with a setting to change it"
    private lateinit var locale: String

    @BeforeEach
    fun english() {
        locale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun restore() {
        KettuStrings.currentLocale = locale
    }

    private fun host(channel: FixtureChannel) = HostModel(
        knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 1 }),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
    )

    /** What becomes of the answer typed on the notification: what is kept, and the plain notices. */
    private fun reply(host: HostModel, text: String? = typed): Triple<List<TypedAnswer>, List<String>, Int> {
        val kept = mutableListOf<TypedAnswer>()
        val plain = mutableListOf<String>()
        var accepted = 0
        host.answerQuestionFromNotification(
            sessionId = "s1",
            requestId = "q1",
            answer = QuestionAnswer(question = 0, choices = if (text == null) listOf(0) else emptyList(), text = text),
            onAccepted = { accepted += 1 },
            onNotSent = { plain += it },
            onTypedUnused = { kept += it },
        )
        return Triple(kept, plain, accepted)
    }

    @Test
    fun `an answer that was not used keeps what was typed`() = runBlocking<Unit> {
        val cases = mapOf(
            "not_found" to TypedAnswer.Unused.GONE,
            "offline" to TypedAnswer.Unused.NOT_RECEIVED,
            "restricted" to TypedAnswer.Unused.NOT_RECEIVED,
            "timeout" to TypedAnswer.Unused.MAY_HAVE_ARRIVED,
        )
        for ((code, why) in cases) {
            val host = host(FixtureChannel().fail("permissions.respond", code, "No"))
            try {
                val (kept, plain, _) = reply(host)
                assertEquals(listOf(TypedAnswer(typed, why, "Studio")), kept, code)
                assertEquals(emptyList<String>(), plain, code)
            } finally {
                host.stop()
            }
        }
    }

    @Test
    fun `an answer that got through keeps nothing`() = runBlocking<Unit> {
        val host = host(FixtureChannel().handle("permissions.respond") { JsonNull })
        try {
            val (kept, plain, accepted) = reply(host)
            assertEquals(emptyList<TypedAnswer>(), kept)
            assertEquals(emptyList<String>(), plain)
            assertEquals(1, accepted)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `text typed while another answer is on its way is kept too`() = runBlocking<Unit> {
        val first = CompletableDeferred<Unit>()
        val channel = FixtureChannel().handle("permissions.respond") {
            first.await()
            JsonNull
        }
        val host = host(channel)
        try {
            reply(host)
            val (kept, _, accepted) = reply(host, "Sunday")
            assertEquals(listOf(TypedAnswer("Sunday", TypedAnswer.Unused.NOT_RECEIVED, "Studio")), kept)
            assertEquals(1, accepted)
            assertEquals(1, channel.recorded.count { it.method == "permissions.respond" })
            first.complete(Unit)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `a tapped option goes on as before`() = runBlocking<Unit> {
        val host = host(FixtureChannel().fail("permissions.respond", "offline", "No"))
        try {
            val (kept, plain, _) = reply(host, text = null)
            assertEquals(emptyList<TypedAnswer>(), kept)
            assertEquals(listOf("Studio didn't get your answer. Open the request to answer it."), plain)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `the words say what happened and what was written`() {
        fun words(why: TypedAnswer.Unused, computer: String? = "Studio") =
            TypedAnswer("Monday", why, computer).let { it.title to it.body }

        assertEquals(
            "Your answer wasn't used" to "This question is no longer waiting. You wrote: Monday",
            words(TypedAnswer.Unused.GONE),
        )
        assertEquals(
            "Your answer wasn't sent" to "Studio didn't get it. You wrote: Monday",
            words(TypedAnswer.Unused.NOT_RECEIVED),
        )
        assertEquals(
            "Your answer may have arrived" to
                "Studio didn't answer. Look in the chat before you send it again. You wrote: Monday",
            words(TypedAnswer.Unused.MAY_HAVE_ARRIVED),
        )
        assertEquals("Your computer didn't get it. You wrote: Monday", words(TypedAnswer.Unused.NOT_RECEIVED, null).second)

        KettuStrings.currentLocale = "zh-Hans"
        assertEquals("你的回答没有生效" to "这个问题已经不在等待了。你写的是：Monday", words(TypedAnswer.Unused.GONE))
        assertEquals("你的回答没有送到" to "Studio 没有收到。你写的是：Monday", words(TypedAnswer.Unused.NOT_RECEIVED))
        assertEquals(
            "你的回答可能已经送到" to "Studio 没有回应。再发之前先到对话里看一下。你写的是：Monday",
            words(TypedAnswer.Unused.MAY_HAVE_ARRIVED),
        )
    }

    @Test
    fun `the text goes into an empty composer only`() = runBlocking<Unit> {
        val host = host(FixtureChannel())
        try {
            val empty = host.sessionModel("s1")
            assertTrue(empty.fillEmptyDraft(typed))
            assertEquals(typed, empty.state.value.draft)

            val written = host.sessionModel("s2")
            written.updateDraft("Half a thought")
            assertFalse(written.fillEmptyDraft(typed))
            assertEquals("Half a thought", written.state.value.draft)

            val attached = host.sessionModel("s3")
            attached.adoptPreSessionDraft("", listOf(Attachment(id = "a1", type = "image", name = "plan.png", mimeType = "image/png", size = 1)))
            assertFalse(attached.fillEmptyDraft(typed))
            assertEquals("", attached.state.value.draft)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `its notification is not the session's own`() {
        val kept = KettuNotificationManager.typedAnswerNotificationId("h1", "s1", "q1")
        assertNotEquals(KettuNotificationManager.sessionNotificationId("h1", "s1"), kept)
        assertNotEquals(KettuNotificationManager.typedAnswerNotificationId("h1", "s1", "q2"), kept)
    }
}
