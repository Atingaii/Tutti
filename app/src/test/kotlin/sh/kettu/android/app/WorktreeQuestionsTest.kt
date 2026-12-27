package cn.sparkon.tutti.app

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.BotDeliveryAction
import sh.kettu.kit.remote.KnownHost

/** A discard shows what it loses before anything goes, and goes straight through when that is nothing. */
class WorktreeQuestionsTest {

    private fun host(seed: Byte, channel: FixtureChannel) = HostModel(
        knownHost = KnownHost(name = "Studio-$seed", publicKey = ByteArray(32) { seed }),
        channel = channel,
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
    )

    private fun work(host: HostModel, targetHostId: String? = null) = DeliveryWork(
        host = host,
        requestId = "r1",
        sessionId = "s1",
        branch = "kettu/x",
        summary = "Fix login",
        targetHostId = targetHostId,
    )

    private val request = """{"id":"r1","botId":"b1","title":"Fix","status":"done"}"""
    private val clean =
        """{"exists":true,"branchExists":true,"head":"a1","uncommitted":0,"unpushed":0,"merged":true,"checkout":"a1"}"""
    private val dirty =
        """{"exists":true,"branchExists":true,"head":"a1","uncommitted":2,"unpushed":0,"merged":false,"checkout":"a1"}"""

    /** What an older computer answers for the same work: nothing that names what would be lost. */
    private val older =
        """{"exists":true,"branchExists":true,"head":"a1","uncommitted":2,"unpushed":0,"merged":false,"others":[]}"""

    private fun FixtureChannel.discards(): List<JsonObject> =
        recorded.filter { it.method == "bots.deliveryAction" }.map { it.params }

    @Test
    fun `a discard that loses work asks first and sends back what was shown`() = runBlocking {
        val channel = FixtureChannel().respondJson("worktrees.inspect", dirty).respondJson("bots.deliveryAction", request)
        val host = host(0x51, channel)
        try {
            val questions = WorktreeQuestions { null }
            var done = 0
            assertNull(questions.answerDelivery(work(host), BotDeliveryAction.DISCARD) { done++ }.getOrThrow())
            assertTrue(channel.discards().isEmpty())
            val question = questions.open.value!!
            assertTrue(question.dropsBranch)
            val shown = question.removal.state.value.inspected!!
            assertEquals(2, shown.uncommitted)

            question.removal.answer(shown)
            assertNotNull(question.removal.state.value.removed)
            assertEquals(shown.expectedJson(), channel.discards().single()["expected"])
            question.done(null)
            assertEquals(1, done)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `a worktree that changed is shown again and kept`() = runBlocking {
        val channel = FixtureChannel()
            .respondJson("worktrees.inspect", dirty)
            .handle("bots.deliveryAction") { throw HostRpcException("conflict", "changed") }
        val host = host(0x52, channel)
        try {
            val questions = WorktreeQuestions { null }
            questions.answerDelivery(work(host), BotDeliveryAction.DISCARD)
            val removal = questions.open.value!!.removal
            channel.respond("worktrees.inspect", KettuJson.parseToJsonElement(dirty.replace("\"uncommitted\":2", "\"uncommitted\":3")))
            removal.answer(removal.state.value.inspected!!)
            assertTrue(removal.state.value.changed)
            assertEquals(3, removal.state.value.inspected?.uncommitted)
            assertEquals(1, channel.discards().size)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `nothing to lose, an older computer and one that is not paired go straight through`() = runBlocking {
        for (answer in listOf(clean, older)) {
            val channel = FixtureChannel().respondJson("worktrees.inspect", answer).respondJson("bots.deliveryAction", request)
            val host = host(0x53, channel)
            try {
                val questions = WorktreeQuestions { null }
                assertNotNull(questions.answerDelivery(work(host), BotDeliveryAction.DISCARD).getOrThrow())
                assertNull(questions.open.value)
                assertFalse("expected" in channel.discards().single())
            } finally {
                host.stop()
            }
        }
        val channel = FixtureChannel().respondJson("worktrees.inspect", dirty).respondJson("bots.deliveryAction", request)
        val host = host(0x54, channel)
        try {
            val questions = WorktreeQuestions { null }
            assertNotNull(questions.answerDelivery(work(host, targetHostId = "elsewhere"), BotDeliveryAction.DISCARD).getOrThrow())
            assertEquals(1, channel.discards().size)
        } finally {
            host.stop()
        }
    }
}
