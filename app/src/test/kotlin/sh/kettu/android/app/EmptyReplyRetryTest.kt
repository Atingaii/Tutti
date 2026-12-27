package cn.sparkon.tutti.app

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.serialization.json.JsonNull
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.remote.KnownHost

class EmptyReplyRetryTest {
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

    private fun withSession(status: String = "ready", answer: suspend () -> Unit, check: (SessionModel, FixtureChannel) -> Unit) {
        val snapshot = """{"session":{"id":"s","agentId":"codex","projectPath":"/app","status":"$status","origin":"user"},
            "entries":[{"kind":"user","id":"ask","content":[{"type":"text","text":"Why?"}]},
            {"kind":"turn_end","id":"end","stopReason":"end_turn","durationMs":90000}],"seq":1}"""
        val channel = FixtureChannel(fallback = { _, _ -> JsonNull })
            .respondJson("sessions.open", snapshot)
            .respondJson("sessions.snapshot", snapshot)
            .respondJson("workflows.suggestions", "[]")
            .respondJson("browser.tabs", "[]")
            .handle("sessions.retryEmpty") { answer(); JsonNull }
        val host = HostModel(KnownHost(name = "Mac", publicKey = ByteArray(32) { 1 }), channel, deviceCache = null, dispatcher = Dispatchers.Unconfined)
        try {
            val session = host.sessionModel("s")
            session.open()
            check(session, channel)
        } finally {
            host.stop()
        }
    }

    private fun FixtureChannel.retries() = recorded.filter { it.method == "sessions.retryEmpty" }.map { it.params }

    @Test
    fun `a press after a failure has the same request id`() {
        var fail = true
        withSession(answer = { if (fail) throw HostRpcException("timeout", "No answer") }) { session, channel ->
            assertTrue(channel.retries().isEmpty())
            session.retryEmptyReply("end")
            assertEquals("No answer", session.state.value.emptyReplyRetry?.error)
            assertTrue(session.state.value.canRetryEmptyReply("end"))
            fail = false
            session.retryEmptyReply("end")
            // Held until the turn that starts is in the thread.
            session.retryEmptyReply("end")

            val sent = channel.retries()
            assertEquals(2, sent.size)
            assertEquals(1, sent.map { it.str("requestId") }.toSet().size)
            assertEquals(listOf("s", "end"), listOf(sent[0].str("sessionId"), sent[0].str("entryId")))
        }
    }

    @Test
    fun `one press at a time`() {
        val gate = CompletableDeferred<Unit>()
        withSession(answer = { gate.await() }) { session, channel ->
            session.retryEmptyReply("end")
            session.retryEmptyReply("end")
            assertEquals(1, channel.retries().size)
            gate.complete(Unit)
        }
    }

    @Test
    fun `an older computer is named as the reason`() {
        withSession(answer = { throw HostRpcException("unknown_method", "unknown_method") }) { session, _ ->
            session.retryEmptyReply("end")
            assertEquals(
                "Kettu on that computer is too old to send it again. Update it there.",
                session.state.value.emptyReplyRetry?.error,
            )
        }
    }

    @Test
    fun `a stored old host failure follows the active language without rewriting host errors`() {
        withSession(answer = { throw HostRpcException("method_not_found", "method_not_found") }) { session, _ ->
            session.retryEmptyReply("end")
            val retry = requireNotNull(session.state.value.emptyReplyRetry)
            assertEquals("Tutti on that computer is too old to send it again. Update it there.", retry.displayError)
            KettuStrings.currentLocale = "zh-CN"
            assertEquals("那台电脑上的 Tutti 版本太旧，无法重新发送，请先在那边更新。", retry.displayError)
            assertEquals("Kettu path", retry.copy(error = "Kettu path").displayError)
        }
    }

    @Test
    fun `sends nothing while a turn runs`() {
        withSession(status = "running", answer = {}) { session, channel ->
            assertFalse(session.state.value.canRetryEmptyReply("end"))
            session.retryEmptyReply("end")
            assertTrue(channel.retries().isEmpty())
        }
    }
}
